"""End-to-end UI tests for Meridian Weather (run in the Jenkins 'Selenium' stage)."""
import os
import time
import uuid

import pymysql
from selenium.webdriver.common.by import By
from selenium.webdriver.support import expected_conditions as EC
from selenium.webdriver.support.ui import WebDriverWait

PASSWORD = "Selenium#Pass1"


def wait(driver, timeout=15):
    return WebDriverWait(driver, timeout)


def test_root_redirects_guest_to_login(driver, base_url):
    driver.get(base_url + "/")
    wait(driver).until(EC.url_contains("/login"))
    assert "Meridian Weather" in driver.title
    assert driver.find_element(By.ID, "email").is_displayed()
    assert driver.find_element(By.ID, "password").is_displayed()


def test_register_form_shows_validation_errors(driver, base_url):
    driver.get(base_url + "/register")
    wait(driver).until(EC.presence_of_element_located((By.ID, "name")))
    driver.find_element(By.CSS_SELECTOR, "button[type=submit]").click()
    errors = wait(driver).until(
        EC.presence_of_all_elements_located((By.CSS_SELECTOR, "p.text-danger"))
    )
    assert len(errors) >= 1


def test_login_with_wrong_password_is_rejected(driver, base_url):
    driver.get(base_url + "/login")
    wait(driver).until(EC.presence_of_element_located((By.ID, "email")))
    driver.find_element(By.ID, "email").send_keys("nobody@gmail.com")
    driver.find_element(By.ID, "password").send_keys("WrongPass#123")
    driver.find_element(By.CSS_SELECTOR, "button[type=submit]").click()
    time.sleep(2)
    assert "/login" in driver.current_url  # still on login page, not dashboard


def test_unknown_route_shows_not_found(driver, base_url):
    driver.get(base_url + "/this-page-does-not-exist")
    body = wait(driver).until(EC.presence_of_element_located((By.TAG_NAME, "body")))
    text = body.text.lower()
    assert "doesn't exist" in text or "not found" in text or "404" in text


def _verification_code(email):
    """Read the 6-digit code straight from MySQL (CI only - no real inbox)."""
    conn = pymysql.connect(
        host=os.environ["DB_HOST"], user=os.environ["DB_USERNAME"],
        password=os.environ["DB_PASSWORD"], database=os.environ["DB_DATABASE"],
    )
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT verification_code FROM users WHERE email=%s", (email,))
            row = cur.fetchone()
            return row[0] if row else None
    finally:
        conn.close()


def test_full_user_journey(driver, base_url):
    """Register -> verify email -> log in -> search a city -> see weather."""
    if not os.environ.get("DB_HOST"):
        import pytest
        pytest.skip("DB access not configured; skipping full journey")

    email = f"selenium.{uuid.uuid4().hex[:8]}@gmail.com"

    driver.get(base_url + "/register")
    wait(driver).until(EC.presence_of_element_located((By.ID, "name"))).send_keys("Selenium Bot")
    driver.find_element(By.ID, "email").send_keys(email)
    driver.find_element(By.ID, "password").send_keys(PASSWORD)
    driver.find_element(By.ID, "password_confirmation").send_keys(PASSWORD)
    driver.find_element(By.CSS_SELECTOR, "button[type=submit]").click()
    wait(driver).until(EC.url_contains("/verify-email"))

    code = None
    for _ in range(10):
        code = _verification_code(email)
        if code:
            break
        time.sleep(1)
    assert code, "verification code was not stored"

    driver.find_element(By.CSS_SELECTOR, "input[placeholder='123456']").send_keys(code)
    driver.find_element(By.CSS_SELECTOR, "button[type=submit]").click()
    wait(driver).until(EC.url_contains("/login"))

    wait(driver).until(EC.presence_of_element_located((By.ID, "email"))).send_keys(email)
    driver.find_element(By.ID, "password").send_keys(PASSWORD)
    driver.find_element(By.CSS_SELECTOR, "button[type=submit]").click()
    wait(driver).until(EC.url_contains("/dashboard"))

    search = wait(driver).until(
        EC.presence_of_element_located((By.CSS_SELECTOR, "input[placeholder^='Search a city']"))
    )
    search.send_keys("Karachi")
    # Click the form's own button so React's onSubmit handler runs
    search.find_element(By.XPATH, "./ancestor::form//button[@type='submit']").click()
    card_title = wait(driver, 20).until(
        EC.visibility_of_element_located((By.XPATH, "//h2[contains(., 'Karachi')]"))
    )
    assert "Karachi" in card_title.text
