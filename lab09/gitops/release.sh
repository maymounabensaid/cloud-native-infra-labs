#!/usr/bin/env bash
# =============================================================================
# release.sh — ce que fait une chaîne d'intégration continue (CI), sans boîte noire
#   1. identifier la version par le commit Git du code
#   2. construire l'image et la pousser dans le registre privé
#   3. écrire le nouveau tag dans le manifeste, committer et pousser dans Git
# Le script ne touche JAMAIS le cluster : c'est Argo CD qui viendra lire Git.
# À lancer depuis la VM usine, dans le dossier ~/lab09-gitops
# =============================================================================
set -euo pipefail

cd ~/lab09-gitops
git pull -q

USINE_IP=$(hostname -I | awk '{print $1}')
TAG=$(git rev-parse --short HEAD)                   # 1. version = empreinte du commit

echo "== Construction de lab09-app:$TAG"
sudo docker build -q --build-arg BUILD="$TAG" -t "localhost:5000/lab09-app:$TAG" app/
sudo docker push -q "localhost:5000/lab09-app:$TAG"  # 2. publication

echo "== Mise à jour du manifeste"
sed -i "s|image: .*/lab09-app:.*|image: $USINE_IP:5000/lab09-app:$TAG|" k8s/lab09-app.yaml
git add k8s/lab09-app.yaml
git commit -q -m "release: lab09-app:$TAG"
git push -q                                         # 3. Git décrit la nouvelle version

echo "== Version $TAG publiée. Argo CD la déploiera à sa prochaine lecture de Git."
