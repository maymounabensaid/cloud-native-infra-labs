# Lab 09 — Du code au déploiement : conteneurs et registre d'images privé

## Objectifs

À la fin de ce lab, vous saurez :

- recréer un cluster k3s avec OpenTofu et **vérifier** qu'il est prêt ;
- préparer dans OpenStack l'infrastructure d'un registre : une VM **hors du cluster**, un **volume Cinder** pour ses données, un **groupe de sécurité** qui limite son accès aux nœuds ;
- héberger un **registre d'images privé** sur cette VM ;
- construire une image à partir du code d'une application, la tester, puis la **publier** dans le registre ;
- configurer les nœuds k3s pour qu'ils téléchargent cette image, et **déployer** l'application ;
- dire, pour chaque étape, **quelle couche** (Infrastructure, Plateforme, Applicatif) en est responsable.

> Au Lab 08, toutes les images venaient d'Internet (Docker Hub). Ici, c'est **vous** qui produisez l'image de l'application, et elle ne quitte jamais votre infrastructure OpenStack.

> Le **Lab 10** reprend directement les ressources de ce lab pour mettre à jour l'application, provoquer des pannes et l'observer avec Prometheus et Grafana.

## L'architecture du lab


<img src="images/lab09-architecture.png" width="95%">

| Couche                     | Ce que vous allez y faire                                             |
| -------------------------- | --------------------------------------------------------------------- |
| Infrastructure (OpenStack) | VM `build-vm`, volume Cinder, groupe de sécurité `build-sg`           |
| Plateforme                 | registre d'images, configuration des nœuds k3s, Deployment et Service |
| Applicatif                 | une petite application Python et son image                            |


## L'application : `lab09-app`

`lab09-app` est un petit service web écrit en Python, en un seul fichier (`app.py`) et sans bibliothèque externe. Il est volontairement très simple : l'objectif du lab n'est pas l'application elle-même, mais **le chemin de son code jusqu'au cluster**.

Quand on l'interroge, il répond qui il est :

```json
{"app": "lab09-app", "version": "1.0", "build": "manuel", "pod": "lab09-app-7c9d8b6f5-x2k4p"}
```

| Champ     | Ce qu'il indique                 | D'où vient la valeur                          |
| --------- | -------------------------------- | --------------------------------------------- |
| `app`     | le nom de l'application          | du code                                       |
| `version` | la version qui répond            | du code (`VERSION` dans `app.py`)             |
| `build`   | l'identifiant de la construction | de l'image (`ARG BUILD` dans le `Dockerfile`) |
| `pod`     | le pod qui a traité la requête   | de Kubernetes (nom d'hôte du conteneur)       |

> Grâce à cette réponse, un simple `curl` montre **quelle version** est déployée et **quel pod** a répondu.

Le service écoute sur le port **8080** et propose deux routes :

| Route      | Réponse           | Utilisée par                                                    |
| ---------- | ----------------- | --------------------------------------------------------------- |
| `/`        | le JSON ci-dessus | les utilisateurs (`curl`)                                       |
| `/healthz` | `ok`              | Kubernetes, pour savoir si le pod est prêt à recevoir du trafic |

## Organisation : trois terminaux

| Terminal | Où                                           | Pour quoi                                                |
| -------- | -------------------------------------------- | -------------------------------------------------------- |
| **T1**   | sur l'EC2                                    | commandes `openstack`, `tofu`, `curl` vers l'application |
| **T2**   | sur le serveur k3s (`ssh $FIP`)              | commandes `kubectl`                                      |
| **T3**   | sur la VM de build (`ssh -J $FIP $BUILD_IP`) | commandes `docker`, construction de l'image              |

> Dans chaque bloc de commandes, l'en-tête **(T1)**, **(T2)** ou **(T3)** indique le terminal à utiliser. `$FIP`, `$AGENT_IP` et `$BUILD_IP` n'existent que sur l'EC2 (T1).

## Parcours du lab

| Section                                  | Couche                      | Où              |
| ---------------------------------------- | --------------------------- | --------------- |
| 1. Recréer le cluster                    | Infrastructure              | T1, T2          |
| 2. Préparer l'infrastructure du registre | Infrastructure              | Horizon, T1, T2 |
| 3. Un registre d'images privé            | Infrastructure → Plateforme | T3              |
| 4. Construire et publier l'image         | Applicatif                  | T3              |
| 5. Faire télécharger l'image par k3s     | Plateforme                  | T1, T2          |
| 6. Synthèse                              | —                           | —               |
| 7. Fin du lab                            | Infrastructure              | T1, T2, T3      |

---

## Avant de commencer

> Exécutez les deux scripts du dossier [`common/`](../common/) du dépôt, **dans cet ordre** :
>
> 1. **`restore_after_reboot.sh`** — remet DevStack en état après un redémarrage de l'EC2 ;
> 2. **`purge_all.sh --yes`** — supprime toutes les ressources des labs précédents.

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
> - **1.4** (T1) Attendre la fin de l'installation de k3s ; (T2) ouvrir le terminal du serveur et vérifier les nœuds.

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

### 1.3. (T1) Enregistrer les adresses du serveur et de l'agent

```bash
cat > ~/lab09.env <<EOF
FIP=$(tofu output -raw server_floating_ip)
AGENT_IP=$(tofu output -json agent_private_ips | grep -oE '10\.70\.0\.[0-9]+' | head -1)
EOF
source ~/lab09.env && cat ~/lab09.env
```

> Dans tout nouveau terminal sur l'EC2 : `export OS_CLOUD=demo` et `source ~/lab09.env`.

### 1.4. Vérifier le cluster

**(T1) À vous : attendre la fin de l'installation de k3s**

cloud-init installe k3s au premier démarrage de chaque VM. Depuis l'EC2, sur le **serveur** puis sur l'**agent** :

- attendez que cloud-init ait terminé ;
- affichez le contenu du fichier `/var/tmp/k3s-ready`.

| VM | Résultat attendu |
| --- | --- |
| serveur | `status: done`, puis `k3s server installed` |
| agent | `status: done`, puis `k3s agent installed` |

> Indices :
> - `ssh <adresse> '<commande>'` exécute une commande sur une VM sans y ouvrir de session ;
> - `cloud-init status` affiche l'état de cloud-init ; une option permet d'**attendre** la fin (`cloud-init status --help`) ;
> - l'agent n'a pas d'IP flottante : il faut passer **en rebond** par le serveur (option `-J` de `ssh`).
>
> Si `ssh` répond `Connection refused`, attendez une minute et relancez.

**(T2) Ouvrir le deuxième terminal sur le serveur**

```bash
source ~/lab09.env && ssh $FIP
```

**(T2) À vous : vérifier les nœuds**

Avec `kubectl`, vérifiez que :

- le cluster contient **deux nœuds**, tous les deux `Ready` ;
- leurs adresses IP internes correspondent à celles des VM (comparez avec `openstack server list` dans T1).

---

## 2. Préparer l'infrastructure du registre d'images (couche Infrastructure)

> **Étapes :**
> - **2.1** (Horizon) Créer le groupe de sécurité `build-sg` et ses deux règles (22 et 5000, depuis `k3s-sg`).
> - **2.2** (Horizon) Lancer la VM `build-vm` sur `k3s-net`.
> - **2.3** (Horizon) Créer le volume `registry-vol` et l'attacher à `build-vm`.
> - **2.4** (T1) Vérifier en CLI, puis enregistrer `BUILD_IP` dans `~/lab09.env` ; (T2) afficher de nouveau les nœuds.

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

**(T2)** Affichez de nouveau les nœuds du cluster.

> **Q2.** `build-vm` est sur le même réseau que les nœuds. Pourquoi n'apparaît-elle pas parmi les nœuds du cluster ? Donnez deux raisons de garder le registre **en dehors** du cluster qui l'utilise.

---

## 3. Un registre d'images privé (Infrastructure → Plateforme)

> **Étapes :** toute la section se fait sur `build-vm` (T3).
> - **3.1** (T3) Ouvrir le terminal sur `build-vm`, en rebond par le serveur.
> - **3.2** (T3) Formater le volume Cinder et le monter sur `/srv/registry`, de façon permanente.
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

**(T3) Rendre le montage permanent**, pour qu'il soit refait à chaque démarrage de la VM, avant Docker

```bash
echo '/dev/vdb /srv/registry ext4 defaults,nofail,x-systemd.before=docker.service 0 2' | sudo tee -a /etc/fstab
sudo findmnt --verify          # attendu : aucune erreur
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
> - **4.1** (T3) Récupérer et lire le code de l'application.
> - **4.2** (T3) Construire l'image v1.
> - **4.3** (T3) La tester localement.
> - **4.4** (T3) La publier dans le registre.
> - **4.5** (T3) Vérifier le contenu du registre.

### 4.1. (T3) Récupérer et lire le code de l'application

**(T3) Télécharger les deux fichiers**

```bash
mkdir -p ~/app && cd ~/app
BASE=https://raw.githubusercontent.com/maymounabensaid/cloud-native-infra-labs/main/lab09
wget -q $BASE/app/app.py -O app.py
wget -q $BASE/app/Dockerfile -O Dockerfile
```

**(T3) Lire le code**

```bash
cat app.py
```

| Partie de `app.py` | Rôle |
| --- | --- |
| `VERSION = "1.0"` | le numéro de version affiché dans la réponse |
| `do_GET` | traite chaque requête : `ok` pour `/healthz`, le JSON pour le reste |
| `log_message` | écrit une ligne par requête sur la sortie standard, lisible avec `docker logs` ou `kubectl logs` |
| `arret` | arrête proprement le service quand Kubernetes supprime le pod (signal `SIGTERM`) |

**(T3) Lire la recette de l'image**

```bash
cat Dockerfile
```

| Instruction | Rôle |
| --- | --- |
| `FROM python:3.12-slim` | image de départ : Python sur un système Linux minimal |
| `ARG BUILD` / `ENV BUILD` | identifiant de la construction (`manuel` par défaut) |
| `WORKDIR` / `COPY app.py .` | place le code dans le dossier `/app` de l'image |
| `USER 1000` | exécute l'application sans les droits `root` |
| `EXPOSE 8080` | documente le port utilisé |
| `CMD ["python", "app.py"]` | commande lancée au démarrage du conteneur |

> **À vous.** Avant de construire l'image, repérez dans `app.py` la ligne à modifier pour publier une version 2. Faudrait-il aussi modifier le `Dockerfile` ?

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

---

## 6. Synthèse

Complétez ce tableau à partir de vos observations :

| Capacité | Qui s'en charge (OpenStack / OpenTofu / Docker / Kubernetes) | Comment l'avez-vous observée ? |
| --- | --- | --- |
| Créer les VM et le réseau du cluster | | |
| Stocker durablement les images | | |
| Limiter l'accès au registre aux seuls nœuds du cluster | | |
| Construire l'image de l'application | | |
| Télécharger l'image sur chaque nœud | | |
| Répartir les requêtes entre les pods | | |

> **Q5.** Résumez en quelques lignes le chemin de votre code, du fichier `app.py` jusqu'au pod qui répond à `curl`. À chaque étape, indiquez la machine et l'outil utilisés.

---

## 7. Fin du lab

**Ne supprimez rien** : le Lab 10 utilise directement ces ressources. Quittez T2 (`exit`) et T3 (`exit` **deux fois**, car `newgrp` a ouvert un second shell), puis arrêtez les VM.

**(T1)**

```bash
openstack server stop build-vm k3s-agent-1 k3s-server
```
