FROM python:3.12-slim
RUN pip install --no-cache-dir tencentcloud-sdk-python-dnspod==3.1.219
COPY dnspod.py /app/dnspod.py
ENTRYPOINT ["python", "/app/dnspod.py"]
