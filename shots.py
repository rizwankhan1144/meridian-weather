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


# ----------------------------------------------------------------- application
d = make_driver(1440, 900)

def app_login_page():
    d.get(APP + "/login"); wait(d, "#email"); time.sleep(1.5); save(d, "app_login")

def app_register_errors():
    d.get(APP + "/register"); wait(d, "#name"); time.sleep(1)
    d.find_element(By.CSS_SELECTOR, "button[type=submit]").click(); time.sleep(1.5)
    save(d, "app_register_validation")

def app_register_filled():
    d.get(APP + "/register"); wait(d, "#name"); time.sleep(1)
    d.find_element(By.ID, "name").send_keys("Rizwan Habib")
    d.find_element(By.ID, "email").send_keys("rizwanhabib1144@gmail.com")
    d.find_element(By.ID, "password").send_keys("Example#2026")
    d.find_element(By.ID, "password_confirmation").send_keys("Example#2026")
    time.sleep(0.5); save(d, "app_register_filled")

def app_verify_page():
    d.get(APP + "/verify-email?email=rizwanhabib1144%40gmail.com"); time.sleep(2.5)
    save(d, "app_verify_email")

def app_login_and_dashboard():
    d.get(APP + "/login"); wait(d, "#email")
    d.find_element(By.ID, "email").send_keys(os.environ["DEMO_EMAIL"])
    d.find_element(By.ID, "password").send_keys(os.environ["DEMO_PASS"])
    time.sleep(0.5); save(d, "app_login_filled")
    d.find_element(By.CSS_SELECTOR, "button[type=submit]").click()
    WebDriverWait(d, 20).until(EC.url_contains("/dashboard")); time.sleep(2.5)
    save(d, "app_dashboard_empty")
    for city, name in (("Karachi", "app_weather_karachi"), ("Islamabad", "app_weather_islamabad"), ("London", "app_weather_london")):
        s = wait(d, "input[placeholder^='Search a city']")
        s.send_keys(Keys.CONTROL, "a"); s.send_keys(Keys.DELETE); s.send_keys(city)
        s.find_element(By.XPATH, "./ancestor::form//button[@type='submit']").click()
        WebDriverWait(d, 20).until(EC.visibility_of_element_located((By.XPATH, f"//h2[contains(., '{city}')]")))
        time.sleep(2); save(d, name, full=True, max_h=1400)
        d.set_window_size(1440, 900)
    s = wait(d, "input[placeholder^='Search a city']")
    s.send_keys(Keys.CONTROL, "a"); s.send_keys(Keys.DELETE); s.send_keys("Atlantisxyz")
    s.find_element(By.XPATH, "./ancestor::form//button[@type='submit']").click(); time.sleep(3)
    save(d, "app_city_not_found")

def app_404():
    d.get(APP + "/this-page-does-not-exist"); time.sleep(2); save(d, "app_404")

for n, f in [("app_login", app_login_page), ("app_register_validation", app_register_errors),
             ("app_register_filled", app_register_filled), ("app_verify_email", app_verify_page),
             ("app_dashboard", app_login_and_dashboard), ("app_404", app_404)]:
    step(n, f)
d.quit()

# ----------------------------------------------------------------- Jenkins
d = make_driver(1440, 900)
J = f"http://{HOST}:8080"

def jenkins_login():
    d.get(J + "/login"); wait(d, "input[name=j_username]"); time.sleep(1)
    save(d, "jenkins_login")
    d.find_element(By.NAME, "j_username").send_keys("admin")
    d.find_element(By.NAME, "j_password").send_keys(os.environ["JENKINS_PASS"])
    d.find_element(By.NAME, "j_password").send_keys(Keys.ENTER); time.sleep(3)
    save(d, "jenkins_dashboard")

def jenkins_pages():
    pages = [
        ("jenkins_job", "/job/meridian-weather/", False, 4),
        ("jenkins_build", "/job/meridian-weather/lastSuccessfulBuild/", False, 3),
        ("jenkins_console", "/job/meridian-weather/lastSuccessfulBuild/console", False, 3),
        ("jenkins_tests", "/job/meridian-weather/lastSuccessfulBuild/testReport/", True, 3),
        ("jenkins_artifacts", "/job/meridian-weather/lastSuccessfulBuild/artifact/reports/", False, 2),
        ("jenkins_credentials", "/manage/credentials/store/system/domain/_/", False, 3),
        ("jenkins_casc", "/manage/configuration-as-code/", False, 3),
        ("jenkins_plugins", "/manage/pluginManager/installed", False, 4),
        ("jenkins_job_config", "/job/meridian-weather/configure", False, 4),
    ]
    for name, path, full, t in pages:
        def go(path=path, name=name, full=full, t=t):
            d.set_window_size(1440, 900); d.get(J + path); time.sleep(t); save(d, name, full=full, max_h=1800)
        step(name, go)

def jenkins_console_tail():
    d.set_window_size(1440, 900)
    d.get(J + "/job/meridian-weather/lastSuccessfulBuild/console"); time.sleep(3)
    d.execute_script("window.scrollTo(0, document.body.scrollHeight)"); time.sleep(1.5)
    save(d, "jenkins_console_end")

step("jenkins_login", jenkins_login)
jenkins_pages()
step("jenkins_console_end", jenkins_console_tail)
d.quit()

# ----------------------------------------------------------------- SonarQube
d = make_driver(1440, 900)
S = f"http://{HOST}:9000"

def sonar():
    d.get(S + "/sessions/new"); wait(d, "input#login", 40); time.sleep(1.5)
    save(d, "sonar_login")
    d.find_element(By.ID, "login").send_keys("admin")
    d.find_element(By.ID, "password").send_keys(os.environ["SONAR_PASS"])
    d.find_element(By.ID, "password").send_keys(Keys.ENTER); time.sleep(4)
    for name, path, t in [("sonar_projects", "/projects", 4),
                          ("sonar_overview", "/dashboard?id=meridian-weather", 6),
                          ("sonar_issues", "/project/issues?id=meridian-weather&resolved=false", 6),
                          ("sonar_measures", "/component_measures?id=meridian-weather", 6),
                          ("sonar_quality_gate", "/quality_gates", 4),
                          ("sonar_activity", "/project/activity?id=meridian-weather", 5)]:
        d.get(S + path); time.sleep(t); save(d, name)

step("sonar", sonar)
d.quit()

# ----------------------------------------------------------------- Grafana
d = make_driver(1600, 1000)
G = f"http://{HOST}:30300"

def grafana():
    d.get(G + "/login"); wait(d, "input[name=user]", 30); time.sleep(1.5)
    save(d, "grafana_login")
    d.find_element(By.NAME, "user").send_keys("admin")
    d.find_element(By.NAME, "password").send_keys(os.environ["GRAFANA_PASS"])
    d.find_element(By.NAME, "password").send_keys(Keys.ENTER); time.sleep(4)
    d.get(G + "/dashboards"); time.sleep(4); save(d, "grafana_dashboards")
    d.get(G + "/d/meridian-weather/?orgId=1&from=now-3h&to=now"); time.sleep(9)
    save(d, "grafana_meridian", full=True, max_h=2300)
    d.set_window_size(1600, 1000)
    for q, name in (("Node Exporter / Nodes", "grafana_node"),
                    ("Kubernetes / Compute Resources / Namespace (Pods)", "grafana_k8s_namespace"),
                    ("Kubernetes / Compute Resources / Cluster", "grafana_k8s_cluster")):
        res = api_get(G + "/api/search?query=" + urllib.parse.quote(q), "admin", os.environ["GRAFANA_PASS"])
        hit = next((r for r in res if r["title"] == q), res[0] if res else None)
        if not hit:
            print("no dashboard", q); continue
        url = G + hit["url"] + "?orgId=1&from=now-3h&to=now"
        if "Namespace" in q:
            url += "&var-namespace=meridian"
        d.get(url); time.sleep(9); save(d, name)
    d.get(G + "/connections/datasources"); time.sleep(4); save(d, "grafana_datasource")
    d.get(G + "/alerting/list"); time.sleep(6); save(d, "grafana_alert_rules")

import urllib.parse
step("grafana", grafana)
d.quit()

# ----------------------------------------------------------------- Prometheus
d = make_driver(1440, 900)
P = f"http://{HOST}:30900"

def prometheus():
    for name, path, t, full in [
        ("prom_targets", "/targets", 5, True),
        ("prom_alerts", "/alerts", 4, True),
        ("prom_probe_graph", "/query?g0.expr=probe_success&g0.tab=graph&g0.range_input=3h", 6, False),
        ("prom_probe_table", "/query?g0.expr=probe_success&g0.tab=table", 5, False),
        ("prom_cpu_graph", "/query?g0.expr=" + urllib.parse.quote('sum by (pod) (rate(container_cpu_usage_seconds_total{namespace="meridian",container!=""}[5m]))') + "&g0.tab=graph&g0.range_input=3h", 6, False),
        ("prom_rules", "/rules", 4, True),
    ]:
        d.set_window_size(1440, 900); d.get(P + path); time.sleep(t); save(d, name, full=full, max_h=2200)

step("prometheus", prometheus)
d.quit()

# ----------------------------------------------------------------- GitHub
d = make_driver(1440, 900)
GH = "https://github.com/rizwankhan1144/meridian-weather"

def github():
    for name, path, t, full in [("gh_repo", "/tree/devops", 5, True),
                                ("gh_commits", "/commits/devops", 5, False),
                                ("gh_branches", "/branches", 4, False),
                                ("gh_jenkinsfile", "/blob/devops/Jenkinsfile", 5, False),
                                ("gh_ansible", "/tree/devops/infra/ansible", 4, False),
                                ("gh_terraform", "/tree/devops/infra/terraform", 4, False),
                                ("gh_k8s", "/tree/devops/k8s", 4, False)]:
        d.set_window_size(1440, 900); d.get(GH + path); time.sleep(t); save(d, name, full=full, max_h=1700)

step("github", github)
d.quit()

json.dump(results, open(f"{OUT}/index.json", "w"), indent=1)
print("TOTAL", len(results))
