"""Lab 10 - version 2 : le même service web, avec des métriques pour Prometheus."""
import json
import os
import random
import signal
import socket
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

VERSION = "2.0"
TAUX_ERREUR = 0.0       # part des requêtes qui échouent (0.3 = 30 %)

# Compteurs de requêtes, par code HTTP. Un compteur ne fait qu'augmenter.
REQUETES = {200: 0, 500: 0}


def metriques():
    """Texte lu par Prometheus sur /metrics : une ligne par série."""
    lignes = [
        "# HELP http_requests_total Nombre de requetes traitees",
        "# TYPE http_requests_total counter",
    ]
    for code, total in REQUETES.items():
        lignes.append(f'http_requests_total{{version="{VERSION}",code="{code}"}} {total}')
    return "\n".join(lignes) + "\n"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/healthz":
            self.repondre(200, "text/plain", "ok")
        elif self.path == "/metrics":
            self.repondre(200, "text/plain; version=0.0.4", metriques())
        else:
            self.page()

    def page(self):
        reponse = {
            "app": "lab09-app",
            "version": VERSION,                          # vient du code
            "build": os.environ.get("BUILD", "manuel"),  # vient du build de l'image
            "pod": socket.gethostname(),                 # vient de Kubernetes
        }
        code = 200
        if random.random() < TAUX_ERREUR:
            code = 500
            reponse["erreur"] = "service de stockage injoignable"
            print("ERREUR service de stockage injoignable (panne simulée)", flush=True)
        REQUETES[code] += 1
        self.repondre(code, "application/json", json.dumps(reponse))

    def repondre(self, code, ctype, texte):
        body = texte.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        # Journal sur la sortie standard, sans les appels automatiques de la plateforme
        if self.path not in ("/healthz", "/metrics"):
            print(f"{self.address_string()} {fmt % args}", flush=True)


def arret(signum, frame):
    # Kubernetes envoie SIGTERM avant de supprimer un pod : on s'arrête proprement
    print("SIGTERM reçu : arrêt du serveur", flush=True)
    sys.exit(0)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, arret)
    print(f"lab09-app version {VERSION} en écoute sur le port 8080", flush=True)
    HTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
