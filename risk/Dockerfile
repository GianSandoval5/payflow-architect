FROM python:3.12-slim
WORKDIR /app
COPY risk/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY risk/engine.py risk/main.py ./
COPY risk/static/ ./static/
USER 10001
EXPOSE 8090
CMD ["python", "-m", "uvicorn", "main:app", "--host=0.0.0.0", "--port=8090", "--no-access-log"]
