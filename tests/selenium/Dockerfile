# Self-contained Selenium test runner: Python + headless Chromium + chromedriver
FROM python:3.12-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends chromium chromium-driver \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /tests
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY . .
ENV BASE_URL=http://frontend
CMD ["pytest", "-v", "--junitxml=/reports/selenium-results.xml"]
