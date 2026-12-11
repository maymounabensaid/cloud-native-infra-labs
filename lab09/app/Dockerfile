FROM python:3.12-slim

# Identifiant du build, fourni avec --build-arg (sinon : "manuel")
ARG BUILD=manuel
ENV BUILD=${BUILD}

WORKDIR /app
COPY app.py .

# Ne pas exécuter l'application en root dans le conteneur
USER 1000
EXPOSE 8080
CMD ["python", "app.py"]
