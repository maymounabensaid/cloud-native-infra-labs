"""Lab 09 - petit service web (bibliothèque standard Python uniquement)."""
import json
import os
import signal
import socket
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

# Modifiez cette valeur pour produire une nouvelle version de l'application
VERSION = "1.0"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/healthz":
            body, ctype = b"ok", "text/plain"
        else:
            body = json.dumps({
                "app": "lab09-app",
                "version": VERSION,                          # vient du code
                "build": os.environ.get("BUILD", "manuel"),  # vient du build de l'image
                "pod": socket.gethostname(),                 # vient de Kubernetes
            }).encode()
            ctype = "application/json"
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        # Journal sur la sortie standard : lisible avec « kubectl logs »
        print(f"{self.address_string()} {fmt % args}", flush=True)


def arret(signum, frame):
    # Kubernetes envoie SIGTERM avant de supprimer un pod : on s'arrête proprement
    print("SIGTERM reçu : arrêt du serveur", flush=True)
    sys.exit(0)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, arret)
    print(f"lab09-app version {VERSION} en écoute sur le port 8080", flush=True)
    HTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
