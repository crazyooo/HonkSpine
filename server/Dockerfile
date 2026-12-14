FROM python:3.12-slim

WORKDIR /app
COPY app.py /app/app.py
COPY web/ /app/web/
RUN mkdir -p /data

ENV PORT=8787
ENV HONK_DB_PATH=/data/honkspine.db
ENV HONK_TZ_OFFSET_HOURS=8

EXPOSE 8787
CMD ["python3", "/app/app.py"]
