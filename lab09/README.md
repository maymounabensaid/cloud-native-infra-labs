# Lab 09 — Du code au déploiement : conteneurs, registre et déploiement continu

## Objectifs

- Recréer le cluster k3s avec OpenTofu, puis ajouter **hors du cluster** une VM `build-vm` qui construit et stocke les images ;
- Héberger un **registre d'images privé** sur cette VM, avec ses données sur un **volume Cinder** et un accès limité par un **groupe de sécurité** ;
- Construire une image, la publier dans le registre, et la faire télécharger par les nœuds k3s ;
- Mettre à jour l'application **sans coupure**, puis survivre à une **version défectueuse** : la diagnostiquer (état des pods, journaux) et revenir en arrière ;
- Dire, pour chaque étape, **quelle couche** (Infrastructure, Plateforme, Exploitation) en est responsable.

> Au Lab 08, toutes les images venaient d'Internet (Docker Hub). Ici, c'est **vous** qui produisez les images, et elles ne quittent jamais votre infrastructure OpenStack.

## L'architecture du lab


<img src="images/lab09-architecture.png" width="95%">

| Couche                     | Ce que vous allez y faire                                             |
| -------------------------- | --------------------------------------------------------------------- |
| Infrastructure (OpenStack) | VM `build-vm`, volume Cinder, groupe de sécurité `build-sg`           |
| Plateforme                 | registre d'images, configuration des nœuds k3s, Deployment et Service |
| Exploitation               | mise à jour sans coupure, diagnostic, retour arrière                  |
| Applicatif                 | une petite application Python, en trois versions                      |

## Organisation : trois terminaux

| Terminal | Où                                           | Pour quoi                                                |
| -------- | -------------------------------------------- | -------------------------------------------------------- |
| **T1**   | sur l'EC2                                    | commandes `openstack`, `tofu`, `curl` vers l'application |
| **T2**   | sur le serveur k3s (`ssh $FIP`)              | commandes `kubectl`                                      |
| **T3**   | sur la VM de build (`ssh -J $FIP $BUILD_IP`) | commandes `docker`, construction des images              |

> Dans chaque bloc de commandes, l'en-tête **(T1)**, **(T2)** ou **(T3)** indique le terminal à utiliser. `$FIP`, `$AGENT_IP` et `$BUILD_IP` n'existent que sur l'EC2 (T1).

## Parcours du lab

| Section | Couche | Où |
| --- | --- | --- |
| 1. Recréer le cluster | Infrastructure | T1 |
| 2. Préparer l'infrastructure du registre | Infrastructure | Horizon, T1, T2 |
| 3. Un registre d'images privé | Infrastructure → Plateforme | T3 |
| 4. Construire et publier la version 1 | Applicatif | T3 |
| 5. Faire télécharger l'image par k3s | Plateforme | T1, T2 |
| 6. Mise à jour sans coupure | Exploitation | T1, T2, T3 |
| 7. Une version défectueuse | Exploitation | T1, T2, T3 |
| 8. Synthèse | — | — |
| 9. Nettoyage | Infrastructure | T2, T3, T1 |

---

## Avant de commencer

> Exécutez les deux scripts du dossier [`common/`](../common/) du dépôt, **dans cet ordre** :
>
> 1. **`restore_after_reboot.sh`** — remet DevStack en état après un redémarrage de l'EC2 ;
> 2. **`purge_all.sh`** — supprime toutes les ressources des labs précédents.

**(T1) Choisir le profil OpenStack, vérifier l'image et la clé SSH**

```bash
export OS_CLOUD=demo
openstack image show ubuntu-24.04 -c status -c size     # attendu : status = active
ls ~/.ssh/lab07 ~/.ssh/lab07.pub
```

> Si l'image manque, recréez-la avec le bloc « Vérifier l'image `ubuntu-24.04` » du Lab 08. Si la clé manque, refaites la partie « clé et `~/.ssh/config` » de la section 1 du Lab 07.

---

## 1. Recréer le cluster (couche Infrastructure)


> **Étapes :**
> - **1.1** (T1) Télécharger le projet OpenTofu et créer l'infrastructure (`tofu apply`).
> - **1.2** (T1) Lister les ressources créées (`tofu state list`).
> - **1.3** (T1) Enregistrer les adresses du serveur et de l'agent dans `~/lab09.env`.


Même procédure qu'au Lab 08 : le dossier `lab07/tofu` décrit le cluster (1 serveur + 1 agent).

### 1.1. (T1) Télécharger le projet OpenTofu, puis créer l'infrastructure

```bash
mkdir -p ~/lab09-tofu && cd ~/lab09-tofu
curl -sL https://github.com/maymounabensaid/cloud-native-infra-labs/archive/refs/heads/main.tar.gz \
  | tar -xz --strip-components=3 cloud-native-infra-labs-main/lab07/tofu
cp terraform.tfvars.example terraform.tfvars      # agent_count = 1
tofu init
tofu apply
```

### 1.2. (T1) Lister les ressources créées par OpenTofu

```bash
tofu state list
```

| Couche OpenStack | Ressource créée               | Nom dans OpenStack                        | Rôle                                                                                                                         |
| ---------------- | ----------------------------- | ----------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| Neutron          | réseau                        | `k3s-net`                                 | réseau privé du cluster                                                                                                      |
| Neutron          | sous-réseau                   | `k3s-subnet` (`10.70.0.0/24`)             | adresses des VM, attribuées par le DHCP                                                                                      |
| Neutron          | routeur + interface           | `k3s-router`                              | sortie vers le réseau `public` (Internet)                                                                                    |
| Neutron          | groupe de sécurité + 7 règles | `k3s-sg`                                  | SSH, ICMP, API Kubernetes (6443) et NodePorts depuis l'extérieur ; 6443, VXLAN (8472/udp) et kubelet (10250) entre les nœuds |
| Neutron          | 2 ports                       | `k3s-server-port`, `k3s-agent-1-port`     | une interface réseau par VM                                                                                                  |
| Neutron          | IP flottante + association    | (adresse dans `$FIP`)                     | accès au serveur depuis l'EC2                                                                                                |
| Nova             | paire de clés                 | `k3s-key`                                 | votre clé publique `~/.ssh/lab07.pub`, injectée dans les VM                                                                  |
| Nova             | 2 instances                   | `k3s-server` (ds2G), `k3s-agent-1` (ds1G) | les nœuds du cluster ; cloud-init y installe k3s                                                                             |
| OpenTofu         | mot de passe aléatoire        | (aucun)                                   | jeton partagé qui permet à l'agent de rejoindre le serveur                                                                   |

> L'image `ubuntu-24.04` et le réseau `public` ne sont **pas** créés par OpenTofu : il les lit seulement (`data` dans le code).

> Trois de ces ressources seront réutilisées en section 2 pour la VM du registre : le réseau **`k3s-net`**, la clé **`k3s-key`** et le groupe **`k3s-sg`** (comme groupe distant autorisé).

### 1.3. (T1) Enregistrer les adresses du serveur et de l'agent

```bash
cat > ~/lab09.env <<EOF
FIP=$(tofu output -raw server_floating_ip)
AGENT_IP=$(tofu output -json agent_private_ips | grep -oE '10\.70\.0\.[0-9]+' | head -1)
EOF
source ~/lab09.env && cat ~/lab09.env
```

> Dans tout nouveau terminal sur l'EC2 : `export OS_CLOUD=demo` et `source ~/lab09.env`.

L'installation de k3s par cloud-init prend une dizaine de minutes. **N'attendez pas** : passez à la section 2, et vous vérifierez le cluster à la fin de la section 2 (étape 2.5).

---

## 2. Préparer l'infrastructure du registre d'images (couche Infrastructure)

> **Étapes :**
> - **2.1** (Horizon) Créer le groupe de sécurité `build-sg` et ses deux règles (22 et 5000, depuis `k3s-sg`).
> - **2.2** (Horizon) Lancer la VM `build-vm` sur `k3s-net`.
> - **2.3** (Horizon) Créer le volume `registry-vol` et l'attacher à `build-vm`.
> - **2.4** (T1) Vérifier en CLI, puis enregistrer `BUILD_IP` dans `~/lab09.env`.
> - **2.5** (T1) Attendre la fin de cloud-init ; (T2) ouvrir le terminal du serveur et vérifier les 2 nœuds `Ready`.

Le registre d'images aura besoin de trois ressources OpenStack : une VM (`build-vm`) pour le faire tourner et construire les images, un volume Cinder pour stocker durablement les images, et un groupe de sécurité pour n'en autoriser l'accès qu'aux nœuds du cluster. La VM est placée sur le réseau du cluster, mais elle **ne fait pas partie** du cluster k3s.

Ces trois ressources se créent dans **Horizon** : connectez-vous au tableau de bord (`http://<IP publique de l'EC2>/dashboard`), avec l'utilisateur `demo`. Vérifiez en haut à gauche que le projet actif est **demo** : vous y verrez le réseau `k3s-net`, la clé `k3s-key` et le groupe `k3s-sg` créés par OpenTofu.

### 2.1. (Horizon) Créer un groupe de sécurité réservé au cluster

Seuls les nœuds du cluster (membres du groupe `k3s-sg`) doivent pouvoir joindre la VM de build : en SSH (rebond par le serveur) et sur le port du registre (5000).

**Créer le groupe** :
- Name : `build-sg`
- Description : `Lab 09 - VM de build et registre d'images`

**Ajouter deux règles** :

| Champ | Règle 1 (SSH) | Règle 2 (registre) |
| --- | --- | --- |
| Rule | Custom TCP Rule | Custom TCP Rule |
| Direction | Ingress | Ingress |
| Open Port / Port | Port : `22` | Port : `5000` |
| Remote | **Security Group** | **Security Group** |
| Security Group | `k3s-sg` | `k3s-sg` |
| Ether Type | IPv4 | IPv4 |

> Le groupe contient aussi deux règles **Egress** créées automatiquement : elles autorisent la VM à sortir (téléchargement de Docker et des images). Ne les supprimez pas.

> **Q1.** Les règles de `build-sg` n'utilisent pas une plage d'adresses (CIDR) mais un **groupe distant** (`k3s-sg`). Qu'est-ce que cela autorise exactement ? Que se passerait-il pour l'accès au registre si un troisième nœud était ajouté au cluster ?

### 2.2. (Horizon) Lancer la VM `build-vm`

**Compute → Instances → Launch Instance**

| Onglet          | Réglage                                                                                       |
| --------------- | --------------------------------------------------------------------------------------------- |
| Details         | Instance Name : `build-vm`                                                                    |
| Source          | Select Boot Source : **Image** ; **Create New Volume : No** ; image `ubuntu-24.04` (flèche ↑) |
| Flavor          | `ds1G`                                                                                        |
| Networks        | `k3s-net` uniquement                                                                          |
| Security Groups | retirez `default`, ajoutez **`build-sg`**                                                     |
| Key Pair        | `k3s-key` (la clé créée par OpenTofu :  `~/.ssh/lab07.pub`)                                   |

### 2.3. (Horizon) Créer le volume et l'attacher à la VM

**Créer le volume** : **Volumes → Volumes → Create Volume**
- Volume Name : `registry-vol`
- Volume Source : No source, empty volume
- Size : `2` Gio

**Attacher le volume** à `build-vm`.

### 2.4. (T1) Vérifier en CLI, puis enregistrer l'adresse de `build-vm`

**(T1) Vérifier ce que vous avez créé dans Horizon**

```bash
openstack server show build-vm -c status -c security_groups -c volumes_attached
```

> Attendu : `ACTIVE`, le groupe `build-sg`, et un volume attaché. Horizon et la CLI utilisent les **mêmes API** OpenStack : ce qui est créé dans l'un est visible dans l'autre.

**(T1) Enregistrer l'adresse de build-vm** (elle servira à toutes les connexions suivantes)

```bash
echo "BUILD_IP=$(openstack port list --server build-vm -f value -c 'Fixed IP Addresses' | grep -oE '10\.70\.0\.[0-9]+')" >> ~/lab09.env
source ~/lab09.env && cat ~/lab09.env
```

### 2.5. Vérifier le cluster

**(T1) Attendre la fin de l'installation de k3s sur le serveur et l'agent**

```bash
ssh $FIP 'cloud-init status --wait; cat /var/tmp/k3s-ready'
ssh -J $FIP $AGENT_IP 'cloud-init status --wait; cat /var/tmp/k3s-ready'
```

> Chaque commande doit se terminer par `status: done` puis `k3s server installed` (serveur) ou `k3s agent installed` (agent).

**(T2) Ouvrir le deuxième terminal sur le serveur**

```bash
source ~/lab09.env && ssh $FIP
```

**(T2) Vérifier le cluster**

```bash
kubectl get nodes -o wide       # 2 nœuds Ready : build-vm n'y figure pas
```

> **Q2.** `build-vm` est sur le même réseau que les nœuds. Pourquoi n'apparaît-elle pas dans `kubectl get nodes` ? Donnez deux raisons de garder le registre **en dehors** du cluster qui l'utilise.

---

## 3. Un registre d'images privé (Infrastructure → Plateforme)

> **Étapes :** toute la section se fait sur `build-vm` (T3).
> - **3.1** (T3) Ouvrir le terminal sur `build-vm`, en rebond par le serveur.
> - **3.2** (T3) Formater le volume Cinder et le monter sur `/srv/registry`.
> - **3.3** (T3) Installer Docker.
> - **3.4** (T3) Lancer le registre et vérifier qu'il répond.

### 3.1. (T3) Ouvrir le troisième terminal sur `build-vm`, en rebond par le serveur

```bash
source ~/lab09.env && ssh -J $FIP $BUILD_IP
```

### 3.2. (T3) Préparer le volume

**(T3) Repérer le disque du volume Cinder**

```bash
lsblk          # le volume de 2 Go apparaît comme un second disque, en général vdb
```

**(T3) Le formater et le monter sur `/srv/registry`**

```bash
sudo mkfs.ext4 -q /dev/vdb
sudo mkdir -p /srv/registry
sudo mount /dev/vdb /srv/registry
df -h /srv/registry
```

### 3.3. (T3) Installer Docker

**(T3) Installer Docker** (environ 2 minutes)

```bash
sudo apt-get update -q && sudo apt-get install -y -q docker.io
sudo docker version --format '{{.Server.Version}}'
```

**(T3) Autoriser l'utilisateur `ubuntu` à utiliser Docker sans `sudo`**

```bash
sudo usermod -aG docker $USER
newgrp docker
```

### 3.4. (T3) Lancer le registre

Le registre est lancé avec ses données sur le volume Cinder :

```bash
docker run -d --name registry --restart always \
  -p 5000:5000 -v /srv/registry:/var/lib/registry registry:2
curl -s http://localhost:5000/v2/_catalog          # attendu : {"repositories":[]}
```

> Le registre est lui-même un conteneur. L'option `-v` place ses données sur le volume Cinder : si le conteneur est supprimé, les images restent.

---

## 4. Construire et publier la version 1 (couche Applicative)

> **Étapes :**
> - **4.1** (T3) Récupérer le code de l'application.
> - **4.2** (T3) Construire l'image v1.
> - **4.3** (T3) La tester localement.
> - **4.4** (T3) La publier dans le registre.
> - **4.5** (T3) Vérifier le contenu du registre.

### 4.1. (T3) Récupérer le code de l'application

```bash
mkdir -p ~/app && cd ~/app
BASE=https://raw.githubusercontent.com/maymounabensaid/cloud-native-infra-labs/main/lab09
wget -q $BASE/app/app.py -O app.py
wget -q $BASE/app/Dockerfile -O Dockerfile
cat Dockerfile
grep -n "VERSION =" app.py
```

### 4.2. (T3) Construire l'image v1

```bash
docker build -t localhost:5000/lab09-app:v1 .
docker images | grep lab09-app
```

### 4.3. (T3) Tester l'image avant de la publier

```bash
docker run -d --rm --name test-v1 -p 8080:8080 localhost:5000/lab09-app:v1
sleep 2 && curl -s http://localhost:8080/; echo      # attendu : "version": "1.0"
docker logs test-v1
docker stop test-v1
```

### 4.4. (T3) Publier l'image dans le registre

```bash
docker push localhost:5000/lab09-app:v1
```

### 4.5. (T3) Vérifier le contenu du registre

```bash
curl -s http://localhost:5000/v2/_catalog                # attendu : {"repositories":["lab09-app"]}
curl -s http://localhost:5000/v2/lab09-app/tags/list     # attendu : {"name":"lab09-app","tags":["v1"]}
sudo du -sh /srv/registry
```

> **Q3.** Où se trouvent physiquement les couches de l'image ? Suivez le chemin jusqu'en bas : répertoire dans le conteneur → répertoire de la VM → disque `vdb` → objet OpenStack → … sur l'EC2. Indice (T1) : `sudo lvs | grep volume-`.

---

## 5. Faire télécharger l'image par k3s (couche Plateforme)

> **Étapes :**
> - **5.1** (T1) Écrire `registries.yaml`, le copier sur le serveur et sur l'agent, redémarrer k3s.
> - **5.2** (T2) Vérifier les nœuds `Ready`, puis définir `REG`.
> - **5.3** (T2) Télécharger le manifest, y inscrire le registre, et le déployer.
> - **5.4** (T1) Tester l'application avec `curl`.
> - **5.5** (T2) Lire les champs du manifest qui protègent les mises à jour.

Par défaut, les nœuds k3s ne téléchargent les images qu'en HTTPS. Notre registre parle HTTP : il faut le déclarer **sur chaque nœud**, dans le fichier `/etc/rancher/k3s/registries.yaml`.

### 5.1. (T1) Écrire `registries.yaml`, puis le copier sur le serveur et sur l'agent

```bash
cat > /tmp/registries.yaml <<EOF
mirrors:
  "$BUILD_IP:5000":
    endpoint:
      - "http://$BUILD_IP:5000"
EOF
cat /tmp/registries.yaml

scp /tmp/registries.yaml $FIP:/tmp/
ssh $FIP 'sudo mkdir -p /etc/rancher/k3s && sudo cp /tmp/registries.yaml /etc/rancher/k3s/ && sudo systemctl restart k3s'

scp -J $FIP /tmp/registries.yaml $AGENT_IP:/tmp/
ssh -J $FIP $AGENT_IP 'sudo mkdir -p /etc/rancher/k3s && sudo cp /tmp/registries.yaml /etc/rancher/k3s/ && sudo systemctl restart k3s-agent'
```

### 5.2. (T2) Vérifier que les deux nœuds sont revenus `Ready`, puis indiquer l'adresse du registre

```bash
kubectl get nodes
export REG=<IP de build-vm>:5000            # valeur de $BUILD_IP, lue dans T1
```

### 5.3. (T2) Récupérer le manifest, y inscrire le registre, et le déployer

```bash
wget -q https://raw.githubusercontent.com/maymounabensaid/cloud-native-infra-labs/main/lab09/k8s/lab09-app.yaml -O ~/lab09-app.yaml
sed -i "s|REGISTRE|$REG|" ~/lab09-app.yaml
grep image: ~/lab09-app.yaml
kubectl apply -f ~/lab09-app.yaml
kubectl get pods -o wide -w             # 3 pods Running, puis Ctrl+C
```

### 5.4. (T1) Tester l'application

```bash
for i in 1 2 3 4; do curl -s http://$FIP:30090/; echo; done
```

> **Q4.** D'où chaque nœud a-t-il téléchargé l'image ? Vérifiez sur l'agent : `ssh -J $FIP $AGENT_IP sudo k3s crictl images | grep lab09`. Pourquoi a-t-il fallu configurer **chaque** nœud, et pas seulement le serveur ?

### 5.5. (T2) Lire les champs du manifest qui protègent les mises à jour

```bash
grep -A4 "strategy:" ~/lab09-app.yaml
grep -E "minReadySeconds|progressDeadlineSeconds" ~/lab09-app.yaml
grep -A4 "readinessProbe:" ~/lab09-app.yaml
grep -A3 "preStop:" ~/lab09-app.yaml
```

| Champ | Rôle |
| --- | --- |
| `maxSurge: 1` / `maxUnavailable: 0` | remplacer les pods un par un, sans jamais descendre sous 3 pods disponibles |
| `minReadySeconds: 5` | un nouveau pod doit rester prêt 5 s avant d'être compté comme disponible |
| `progressDeadlineSeconds: 90` | au-delà de 90 s sans progrès, la mise à jour est déclarée en échec |
| `readinessProbe` sur `/healthz` | un pod ne reçoit du trafic que s'il répond ; c'est la route `/healthz` de `app.py` |
| `preStop` (`sleep 3`) | à l'arrêt, le pod attend 3 s : le Service a le temps de le retirer |

---

## 6. Mise à jour sans coupure (couche Exploitation)

> **Étapes :**
> - **6.1** (T1) Lancer la boucle de requêtes, et la laisser tourner.
> - **6.2** (T3) Produire, construire et pousser la v2.
> - **6.3** (T2) Déployer la v2 et noter la raison du changement.
> - **6.4** (T2) Suivre le remplacement des pods et comparer les ReplicaSets.
> - **6.5** (T1) Observer la boucle pendant la mise à jour.

### 6.1. (T1) Lancer une boucle de requêtes

Laissez-la tourner pendant toute la section. Elle affiche la version qui répond, ou `ERREUR` :

```bash
while true; do
  V=$(curl -s --max-time 1 http://$FIP:30090/ | grep -oE '"version": "[^"]+"' | cut -d'"' -f4)
  echo -n "${V:-ERREUR} "
  sleep 0.3
done
```

### 6.2. (T3) Produire la version 2

```bash
cd ~/app
sed -i 's/^VERSION = .*/VERSION = "2.0"/' app.py
docker build -t localhost:5000/lab09-app:v2 .
docker push localhost:5000/lab09-app:v2
```

### 6.3. (T2) Déployer la v2 et noter la raison du changement

```bash
kubectl set image deployment/lab09-app web=$REG/lab09-app:v2
kubectl annotate deployment/lab09-app kubernetes.io/change-cause="v2 : nouvelle version" --overwrite
```

### 6.4. (T2) Suivre le remplacement des pods

```bash
kubectl rollout status deployment/lab09-app
kubectl get replicasets -l app=lab09-app
```

### 6.5. (T1) Observer la boucle

Observez la boucle pendant la mise à jour, puis laissez-la tourner.

> **Q5.** La boucle a-t-elle affiché `ERREUR` ? Pendant combien de temps les versions `1.0` et `2.0` ont-elles répondu en même temps ? Quel est le rôle de `maxUnavailable: 0` et de la `readinessProbe` ? Comparez avec OpenStack : comment mettriez-vous à jour sans coupure une application installée dans une VM Nova ?

---

## 7. Une version défectueuse : diagnostiquer et revenir en arrière (couche Exploitation)

> **Étapes :**
> - **7.1** (T3) Produire, construire et pousser une v3 qui plante.
> - **7.2** (T2) Déployer la v3 et attendre le message d'échec (environ 90 s).
> - **7.3** (T1) Observer la boucle : quelle version répond ?
> - **7.4** (T2) Diagnostiquer : le symptôme (`get pods`), puis la cause (`logs --previous`).
> - **7.5** (T2) Consulter l'historique et revenir à la v2 (`rollout undo`).
> - **7.6** (T1) Arrêter la boucle.

### 7.1. (T3) Produire une version 3 qui plante au démarrage

```bash
cd ~/app
sed -i 's/^VERSION = .*/VERSION = "3.0"\nraise RuntimeError("bug introduit dans la v3")/' app.py
docker build -t localhost:5000/lab09-app:v3 .
docker push localhost:5000/lab09-app:v3
curl -s http://localhost:5000/v2/lab09-app/tags/list      # attendu : v1, v2 et v3
```

### 7.2. (T2) Déployer la v3, puis suivre la mise à jour

```bash
echo "REG=$REG"
kubectl set image deployment/lab09-app web=$REG/lab09-app:v3
kubectl annotate deployment/lab09-app kubernetes.io/change-cause="v3 : nouvelle version" --overwrite
kubectl rollout status deployment/lab09-app     # attendez le message d'erreur (environ 90 s)
```

> Le message `error: deployment "lab09-app" exceeded its progress deadline` est **attendu** : Kubernetes déclare la mise à jour en échec, car aucun nouveau pod n'est devenu disponible en 90 s.

### 7.3. (T1) Observer la boucle

Quelle version répond ? Y a-t-il des `ERREUR` ?

### 7.4. (T2) Diagnostiquer : le symptôme, puis la cause

**(T2) Le symptôme**

```bash
kubectl get pods -l app=lab09-app
```

> Le pod v3 passe par les statuts `Error` puis `CrashLoopBackOff` : Kubernetes le redémarre en espaçant de plus en plus les tentatives.

**(T2) La cause** — commande de base, avec le nom du pod qui redémarre :

```bash
kubectl logs <nom-du-pod-v3> --previous      # journal de sa dernière exécution, avant le plantage
```

> `--previous` est nécessaire : le conteneur actuel vient de redémarrer et n'a encore rien écrit. L'erreur se trouve dans l'exécution **précédente**.

### 7.5. (T2) Consulter l'historique, puis revenir à la version précédente

**(T2) Afficher l'historique des versions** : une révision par version déployée. Notez leurs numéros.

```bash
kubectl rollout history deployment/lab09-app
```

**(T2) Revenir à la version précédente**

```bash
kubectl rollout undo deployment/lab09-app
```

**(T2) Suivre le retour arrière** — attendu : `successfully rolled out`

```bash
kubectl rollout status deployment/lab09-app
```

**(T2) Vérifier les pods** : le pod v3 a disparu, il reste 3 pods v2.

```bash
kubectl get pods -l app=lab09-app
```

**(T2) Afficher de nouveau l'historique** : la v2 réapparaît, avec un nouveau numéro de révision.

```bash
kubectl rollout history deployment/lab09-app
```

### 7.6. (T1) Arrêter la boucle

Arrêtez la boucle avec `Ctrl+C`.

> **Q6.** Pourquoi les utilisateurs n'ont-ils jamais vu la v3 ? Quelle commande vous a montré le **symptôme**, et laquelle la **cause** exacte de la panne ? Kubernetes est-il revenu en arrière tout seul après le message d'erreur ?
>
> **Q7.** Dans `rollout history`, d'où vient le texte de la colonne `CHANGE-CAUSE` ? Imaginez qu'un collègue ait déployé la v3 un vendredi soir, sans annotation : le cluster peut-il dire **qui** l'a déployée et **pourquoi** ? Que manque-t-il ?

---

## 8. Synthèse

Complétez ce tableau à partir de vos observations :

| Capacité                                               | Qui s'en charge (OpenStack / Kubernetes / Docker ) | Comment l'avez-vous observée ? |
| ------------------------------------------------------ | -------------------------------------------------- | ------------------------------ |
| Stocker durablement les images                         |                                                    |                                |
| Limiter l'accès au registre aux seuls nœuds du cluster |                                                    |                                |
| Construire l'image d'une nouvelle version              |                                                    |                                |
| Indiquer aux nœuds comment joindre le registre         |                                                    |                                |
| Remplacer les pods sans coupure                        |                                                    |                                |
| Empêcher une version défectueuse de recevoir du trafic |                                                    |                                |
| Trouver la cause d'une panne                           |                                                    |                                |
| Revenir à la version précédente                        |                                                    |                                |
| Savoir qui a déployé quoi, et pourquoi                 |                                                    |                                |

---

## 9. Nettoyage (obligatoire)

> **Étapes :**
> - **9.1** (T2) Supprimer l'application, puis quitter le serveur ; (T3) quitter `build-vm`.
> - **9.2** (T1) Supprimer d'abord ce qu'OpenTofu ne connaît pas : `build-vm`, `registry-vol`, `build-sg`.
> - **9.3** (T1) Oublier les clés d'hôte, puis `tofu destroy`.
> - **9.4** (T1) Vérifier qu'il ne reste rien, et supprimer `~/lab09.env`.

### 9.1. Supprimer l'application et quitter les VM

**(T2) Supprimer l'application, puis quitter le serveur**

```bash
kubectl delete -f ~/lab09-app.yaml
exit
```

**(T3) Quitter build-vm** : `exit`.

### 9.2. (T1) Supprimer d'abord ce qu'OpenTofu ne connaît pas

`build-vm`, son volume et son groupe de sécurité :

```bash
export OS_CLOUD=demo && source ~/lab09.env
openstack server delete build-vm --wait
openstack volume delete registry-vol
openstack security group delete build-sg
```

### 9.3. (T1) Détruire l'infrastructure du cluster

```bash
ssh-keygen -R $FIP; ssh-keygen -R $AGENT_IP; ssh-keygen -R $BUILD_IP
cd ~/lab09-tofu && tofu destroy
```

### 9.4. (T1) Vérifier qu'il ne reste rien, et supprimer le fichier d'adresses

```bash
openstack server list
openstack volume list
openstack network list
rm -f ~/lab09.env
```
