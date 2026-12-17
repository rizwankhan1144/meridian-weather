"""Capture real screenshots of the running Meridian Weather system (run on the EC2 server).
Env: APP, JENKINS_PASS, GRAFANA_PASS, SONAR_PASS, DEMO_EMAIL, DEMO_PASS, OUT
"""
import base64, json, os, time, traceback, urllib.request
from io import BytesIO

from PIL import Image
from selenium import webdriver
from selenium.webdriver.chrome.service import Service
from selenium.webdriver.common.by import By
from selenium.webdriver.common.keys import Keys
from selenium.webdriver.support import expected_conditions as EC
from selenium.webdriver.support.ui import WebDriverWait

APP = os.environ.get("APP", "http://52.205.53.77")
HOST = os.environ.get("HOST", "52.205.53.77")
OUT = os.environ.get("OUT", "/out")
os.makedirs(OUT, exist_ok=True)
results = {}


def make_driver(w=1440, h=900):
    o = webdriver.ChromeOptions()
    for a in ("--headless=new", "--no-sandbox", "--disable-dev-shm-usage", "--hide-scrollbars",
              f"--window-size={w},{h}", "--force-device-scale-factor=1", "--lang=en-US"):
        o.add_argument(a)
    o.binary_location = "/usr/bin/chromium"
    d = webdriver.Chrome(service=Service("/usr/bin/chromedriver"), options=o)
    d.set_page_load_timeout(60)
    return d


def save(d, name, full=False, max_h=2600, crop=None):
    if full:
        h = d.execute_script("return Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)")
        d.set_window_size(d.get_window_size()["width"], min(max(h, 600), max_h))
        time.sleep(1.5)
    png = d.get_screenshot_as_png()
    im = Image.open(BytesIO(png)).convert("RGB")
    if crop:
        im = im.crop(crop)
    im.save(f"{OUT}/{name}.jpg", "JPEG", quality=84, optimize=True)
    results[name] = im.size


def step(name, fn):
    try:
        fn()
        print("OK  ", name, results.get(name))
    except Exception as e:  # keep going; report at the end
        print("FAIL", name, repr(e)[:300])
        traceback.print_exc(limit=1)


def wait(d, css, t=20):
    return WebDriverWait(d, t).until(EC.presence_of_element_located((By.CSS_SELECTOR, css)))


def api_get(url, user, pw):
    req = urllib.request.Request(url, headers={"Authorization": "Basic " + base64.b64encode(f"{user}:{pw}".encode()).decode()})
    return json.load(urllib.request.urlopen(req, timeout=20))



import subprocess
def clean_sonar(d):
    d.execute_script("""
      for (const b of document.querySelectorAll('button')) {
        const t = (b.innerText||'').trim();
        if (['Dismiss','Close','Got it','Skip'].includes(t)) { try { b.click(); } catch(e){} }
      }
      document.querySelectorAll('[role=alert], .global-banner, [class*=Banner], [class*=banner]').forEach(e => e.style.display='none');
    """)
    time.sleep(1.5)

# 1) Sign-up -> verify page (real flow; sends one verification email)
d = make_driver(1440, 900)
def verify():
    d.get(APP + "/register"); wait(d, "#name"); time.sleep(1)
    d.find_element(By.ID, "name").send_keys("Rizwan Habib")
    d.find_element(By.ID, "email").send_keys(os.environ["REG_EMAIL"])
    d.find_element(By.ID, "password").send_keys("Meridian#2026")
    d.find_element(By.ID, "password_confirmation").send_keys("Meridian#2026")
    d.find_element(By.CSS_SELECTOR, "button[type=submit]").click()
    WebDriverWait(d, 20).until(EC.url_contains("/verify-email")); time.sleep(2)
    save(d, "app_verify_email")
step("app_verify_email", verify)
d.quit()

# 2) Jenkins stage view, wide window
d = make_driver(2300, 1000)
J = f"http://{HOST}:8080"
def jstage():
    d.get(J + "/login"); wait(d, "input[name=j_username]")
    d.find_element(By.NAME, "j_username").send_keys("admin")
    d.find_element(By.NAME, "j_password").send_keys(os.environ["JENKINS_PASS"]); d.find_element(By.NAME, "j_password").send_keys(Keys.ENTER); time.sleep(3)
    d.get(J + "/job/meridian-weather/"); time.sleep(5)
    el = d.find_element(By.CSS_SELECTOR, "#pipeline-box, .cbwf-stage-view, table.jobsTable")
    d.execute_script("arguments[0].scrollIntoView({block:'start'}); window.scrollBy(0,-60)", el); time.sleep(1.5)
    save(d, "jenkins_stage_view_wide")
    d.get(J + "/job/meridian-weather/lastSuccessfulBuild/pipeline-graph/"); time.sleep(5)
    save(d, "jenkins_pipeline_graph")
    d.get(J + "/job/meridian-weather/buildTimeTrend"); time.sleep(4)
    save(d, "jenkins_build_trend")
step("jenkins_stage", jstage)
d.quit()

# 3) Prometheus, readable viewports
d = make_driver(1440, 900)
P = f"http://{HOST}:30900"
def prom():
    for name, path, t in [("prom_targets", "/targets?search=blackbox", 5),
                          ("prom_targets_all", "/targets", 5),
                          ("prom_alerts", "/alerts?search=meridian", 5),
                          ("prom_rules", "/rules?search=meridian", 5),
                          ("prom_probe_graph", "/query?g0.expr=probe_success&g0.tab=graph&g0.range_input=30m", 6),
                          ("prom_probe_duration", "/query?g0.expr=probe_duration_seconds&g0.tab=graph&g0.range_input=30m", 6)]:
        d.get(P + path); time.sleep(t); save(d, name)
step("prometheus", prom)
d.quit()

# 4) SonarQube without pop-ups
d = make_driver(1440, 900)
S = f"http://{HOST}:9000"
def sonar():
    d.get(S + "/sessions/new"); time.sleep(6)
    inputs = [e for e in d.find_elements(By.CSS_SELECTOR, "input") if e.is_displayed()]
    user = next(e for e in inputs if e.get_attribute("type") == "text")
    pw = next(e for e in inputs if e.get_attribute("type") == "password")
    user.send_keys("admin"); pw.send_keys(os.environ["SONAR_PASS"]); pw.send_keys(Keys.ENTER); time.sleep(6)
    for name, path, t in [("sonar_projects", "/projects", 6),
                          ("sonar_overview", "/dashboard?id=meridian-weather", 8),
                          ("sonar_overall", "/dashboard?id=meridian-weather&codeScope=overall", 8),
                          ("sonar_issues", "/project/issues?id=meridian-weather&resolved=false", 8),
                          ("sonar_measures", "/component_measures?id=meridian-weather", 8),
                          ("sonar_quality_gate", "/quality_gates", 6),
                          ("sonar_activity", "/project/activity?id=meridian-weather", 6)]:
        d.get(S + path); time.sleep(t); clean_sonar(d); clean_sonar(d); save(d, name)
step("sonar", sonar)
d.quit()
print("TOTAL", len(results))
