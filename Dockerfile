FROM python:3.12-slim
RUN apt-get update && apt-get install -y --no-install-recommends chromium chromium-driver fonts-liberation fonts-dejavu-core fonts-noto-core fonts-noto-color-emoji && rm -rf /var/lib/apt/lists/*
RUN pip install --no-cache-dir selenium==4.27.1 pillow
