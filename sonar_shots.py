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



d = make_driver(1440, 900)
S = f"http://{HOST}:9000"
def sonar():
    d.get(S + "/sessions/new"); time.sleep(6)
    inputs = WebDriverWait(d, 40).until(lambda drv: [e for e in drv.find_elements(By.CSS_SELECTOR, "input") if e.is_displayed()])
    print("inputs:", [(e.get_attribute("id"), e.get_attribute("name"), e.get_attribute("type")) for e in inputs])
    save(d, "sonar_login")
    user = next(e for e in inputs if e.get_attribute("type") in ("text", "email") or "login" in (e.get_attribute("name") or ""))
    pw = next(e for e in inputs if e.get_attribute("type") == "password")
    user.send_keys("admin"); pw.send_keys(os.environ["SONAR_PASS"]); pw.send_keys(Keys.ENTER); time.sleep(6)
    print("after login url:", d.current_url)
    for name, path, t in [("sonar_projects", "/projects", 6),
                          ("sonar_overview", "/dashboard?id=meridian-weather", 8),
                          ("sonar_issues", "/project/issues?id=meridian-weather&resolved=false", 8),
                          ("sonar_measures", "/component_measures?id=meridian-weather", 8),
                          ("sonar_hotspots", "/security_hotspots?id=meridian-weather", 8),
                          ("sonar_quality_gate", "/quality_gates", 6),
                          ("sonar_activity", "/project/activity?id=meridian-weather", 6)]:
        d.get(S + path); time.sleep(t); save(d, name)
step("sonar", sonar)
d.quit()
print("TOTAL", len(results))
