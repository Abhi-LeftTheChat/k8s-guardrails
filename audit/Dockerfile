FROM python:3.13.11-slim-bookworm
WORKDIR /app
COPY requirements.txt .
RUN sed '/^pytest==/d' requirements.txt > /tmp/requirements-runtime.txt \
    && pip install --no-cache-dir -r /tmp/requirements-runtime.txt \
    && rm /tmp/requirements-runtime.txt
COPY report.py .
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
USER 65532:65532
ENTRYPOINT ["python", "/app/report.py"]
