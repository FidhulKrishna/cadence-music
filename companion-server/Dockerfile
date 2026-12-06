FROM python:3.12-slim

RUN apt-get update && apt-get install -y --no-install-recommends \
    ffmpeg \
    libchromaprint-tools \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY cadence_server ./cadence_server
COPY scripts ./scripts

ENV CADENCE_HOST=0.0.0.0
ENV CADENCE_PORT=8742
ENV CADENCE_DATA_DIR=/data

EXPOSE 8742
VOLUME ["/data"]

CMD ["python3", "scripts/run.py"]
