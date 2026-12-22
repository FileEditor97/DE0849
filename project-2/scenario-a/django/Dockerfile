FROM python:3.15.3-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .
# Admin CSS/JS, served by WhiteNoise. The key only satisfies the settings during the build.
RUN DJANGO_SECRET_KEY=build-only python manage.py collectstatic --noinput
# A new named volume copies this ownership, so the non-root user can write the database
RUN useradd --system --uid 10001 app && mkdir -p /app/data && chown app /app/data

USER app
EXPOSE 8000
CMD ["sh", "/app/entrypoint.sh"]
