# Lab 08 — Kubernetes sur OpenStack : déployer, faire évoluer et observer une application

## Objectifs


- Recréer le cluster du Lab 07 en une seule commande avec OpenTofu ;
- Déployer une application composée de **trois microservices** ;
- Observer cinq capacités de la plateforme : **état désiré**, **découverte de services**, **auto-réparation**, **mise à l'échelle**, **mise à jour sans coupure** ;
- Utiliser les outils d'**observabilité** de Kubernetes (événements, journaux, métriques) pour comprendre ce que fait la plateforme ;
- Dire, pour chaque capacité, **quelle couche** (Kubernetes ou OpenStack) en est responsable.
> Les objets Kubernetes (Deployment, Service…) ne sont pas étudiés en détail ici : le manifest est fourni. On s'intéresse à **ce que fait la plateforme**, pas à la façon d'écrire les fichiers.

## L'application : Guestbook

*Guestbook* (livre d'or) est l'application d'exemple de la [documentation Kubernetes](https://kubernetes.io/docs/tutorials/stateless-application/guestbook/), adaptée pour ce lab. On y écrit des messages qui sont enregistrés dans une base Redis. Elle est découpée en trois microservices, chacun avec son propre Deployment et son propre Service :


| Microservice     | Rôle                                                  | Réplicas | Service (type, port)              | Étiquettes des pods                            | Sélecteur du Service (`spec.selector`) | Avec ou sans état |
| ---------------- | ----------------------------------------------------- | -------- | --------------------------------- | ---------------------------------------------- | -------------------------------------- | ----------------- |
| `frontend`       | page web (PHP) : reçoit les requêtes des utilisateurs | 3        | NodePort : `80` (`nodePort: 30080`) | `app: guestbook`, `tier: frontend`             | `app: guestbook`, `tier: frontend`     | **sans état**     |
| `redis-leader`   | base Redis qui reçoit les **écritures**               | 1        | ClusterIP (interne) : `6379`      | `app: redis`, `role: leader`, `tier: backend`  | `app: redis`, `role: leader`           | **avec état**     |
| `redis-follower` | copies de Redis qui servent les **lectures**          | 2        | ClusterIP (interne) : `6379`      | `app: redis`, `role: follower`, `tier: backend`| `app: redis`, `role: follower`         | **avec état**     |

> Le Service envoie le trafic à tous les pods dont les étiquettes correspondent à son **sélecteur**. Les pods Redis portent tous `app: redis` : c'est l'étiquette `role` qui distingue le leader des followers.

<img src="images/lab08-guestbook.png" width="90%">


## Organisation : deux terminaux

| Terminal | Où                              | Pour quoi                                                |
| -------- | ------------------------------- | -------------------------------------------------------- |
| **T1**   | sur l'EC2                       | commandes `openstack`, `tofu`, `curl` vers l'application |
| **T2**   | sur le serveur k3s (`ssh $FIP`) | commandes `kubectl`                                      |

> Dans chaque bloc de commandes, l'en-tête **(T1)** ou **(T2)** indique le terminal à utiliser. 

> `$FIP` et `$AGENT_IP` n'existent que sur l'EC2 (T1). Sur le serveur (T2), utilisez `localhost:30080` pour joindre l'application.

---

## Avant de commencer

> Exécutez les deux scripts du dossier [`common/`](../common/) du dépôt, **dans cet ordre** :
>
> 1. **`restore_after_reboot.sh`** — remet DevStack en état après un redémarrage de l'EC2 ;
> 2. **`purge_all.sh`** — supprime toutes les ressources des labs précédents.
>
> Récupérez-les de nouveau avec `wget -O` (voir [purge-all.md](../common/purge-all.md)) : la dernière version de `purge_all.sh` conserve l'image `ubuntu-24.04`.

**(T1) Choisir le profil OpenStack**

```bash
export OS_CLOUD=demo
```

**(T1) Vérifier l'image `ubuntu-24.04`, et la recréer si besoin**

```bash
REL=20261017
BASE=https://cloud-images.ubuntu.com/releases/noble/release-$REL
IMG=~/ubuntu-24.04-server-cloudimg-amd64.img

if ! openstack image show ubuntu-24.04 >/dev/null 2>&1; then
  [ -f "$IMG" ] || wget -q --show-progress -O "$IMG" $BASE/ubuntu-24.04-server-cloudimg-amd64.img
  openstack image create ubuntu-24.04 \
    --disk-format qcow2 --container-format bare \
    --property cloudimg_release=$REL \
    --file "$IMG"
fi
openstack image show ubuntu-24.04 -c status -c size     # attendu : status = active
```

> Si l'image existe déjà, le bloc ne fait rien. Sinon, il la télécharge (environ 620 Mo) et l'importe dans Glance : comptez quelques minutes.

**(T1) Vérifier la clé SSH du Lab 07**

```bash
ls ~/.ssh/lab07 ~/.ssh/lab07.pub
```

> Si la clé manque, refaites la partie « clé et `~/.ssh/config` » de la section 1 du Lab 07.

## 1. Recréer le cluster en une commande (couche Infrastructure)

Au Lab 07, vous avez construit le cluster à la main : une vingtaine de commandes. Le dossier `lab07/tofu` décrit **exactement la même infrastructure** avec OpenTofu, et installe k3s automatiquement au démarrage des VM grâce à cloud-init.

**(T1) Télécharger le projet OpenTofu**

```bash
mkdir -p ~/lab08-tofu && cd ~/lab08-tofu
curl -sL https://github.com/maymounabensaid/cloud-native-infra-labs/archive/refs/heads/main.tar.gz \
  | tar -xz --strip-components=3 cloud-native-infra-labs-main/lab07/tofu
```

**(T1) Préparer le fichier de variables**

```bash
cp terraform.tfvars.example terraform.tfvars
cat terraform.tfvars        # cloud = "demo", agent_count = 1, public_key_path = "~/.ssh/lab07.pub"
```

**(T1) Initialiser le projet** (téléchargement des providers)

```bash
tofu init
```

**(T1) Créer l'infrastructure**, en mesurant le temps nécessaire :

```bash
time tofu apply
```

**(T1) Afficher les adresses du cluster**

```bash
tofu output
```

**(T1) Enregistrer les adresses du serveur et de l'agent**

```bash
cat > ~/lab08.env <<EOF
FIP=$(tofu output -raw server_floating_ip)
AGENT_IP=$(tofu output -json agent_private_ips | grep -oE '10\.70\.0\.[0-9]+' | head -1)
EOF
source ~/lab08.env && cat ~/lab08.env
```

> Les IP des VM sont attribuées par le DHCP de Neutron : contrairement au Lab 07, elles ne sont pas fixes. On les lit donc dans les sorties d'OpenTofu (`tofu output`).

> Dans tout nouveau terminal sur l'EC2 : `export OS_CLOUD=demo` et `source ~/lab08.env`.

**(T1) Attendre la fin de l'installation de k3s sur le serveur**

```bash
ssh $FIP 'cloud-init status --wait; cat /var/tmp/k3s-ready'
```

**(T1) Attendre la fin de l'installation de k3s sur l'agent**, en rebond par le serveur :

```bash
ssh -J $FIP $AGENT_IP 'cloud-init status --wait; cat /var/tmp/k3s-ready'
```

> Chaque commande doit se terminer par `status: done` puis `k3s server installed` (serveur) ou `k3s agent installed` (agent). L'agent n'a pas d'IP flottante : on l'atteint **en rebond** par le serveur (`ssh -J`).

> Si `ssh` répond `Connection refused`, la VM n'a pas fini de démarrer : attendez une minute et relancez. Si `ssh` signale `REMOTE HOST IDENTIFICATION HAS CHANGED`, supprimez l'ancienne clé d'hôte : `ssh-keygen -R $FIP` (ou `ssh-keygen -R $AGENT_IP` pour l'agent).

**(T2) Ouvrir le second terminal et se connecter au serveur**

Ouvrez un nouveau terminal sur l'EC2. Comme tout nouveau terminal, il ne connaît pas encore les variables de `~/lab08.env` : chargez-les, puis connectez-vous au serveur.

```bash
source ~/lab08.env && ssh $FIP
```

> `source` s'exécute sur l'EC2, **avant** la connexion : il donne sa valeur à `$FIP`. À partir de l'invite `ubuntu@k3s-server`, T2 est sur le serveur, et toutes les commandes `(T2)` suivantes s'y exécutent.

**(T2) Vérifier le cluster**

```bash
kubectl get nodes -o wide   # 2 nœuds Ready
```
---

## 2. État désiré : déployer l'application

On **décrit** l'application voulue (3 Deployments, 3 Services) dans un seul fichier, et on le donne à Kubernetes. C'est tout.

**(T2) Créer le manifest**

Le manifest de l'application est fourni dans le dépôt du cours : [`lab08/k8s/guestbook.yaml`](k8s/guestbook.yaml). Créez le fichier sur le serveur, puis collez-y son contenu :

```bash
nano ~/guestbook.yaml
```

> Sur GitHub, ouvrez `lab08/k8s/guestbook.yaml`, cliquez sur le bouton **Copy raw file**, puis collez dans `nano` (clic droit, ou `Ctrl+Shift+V`). Enregistrez avec `Ctrl+O`, `Entrée`, puis quittez avec `Ctrl+X`.

**(T2) Vérifier le fichier**

```bash
grep -E "^kind:|^  name:" ~/guestbook.yaml      # attendu : 3 Deployments et 3 Services
```

**(T2) Envoyer le manifest à Kubernetes**

```bash
kubectl apply -f ~/guestbook.yaml
```

**(T2) Afficher les objets créés**

```bash
kubectl get deployments,services
```

**(T2) Suivre le démarrage des pods**

```bash
kubectl get pods -o wide -w        # attendre que tous soient Running, puis Ctrl+C
```

> Le premier déploiement télécharge les images des conteneurs : comptez quelques minutes.

**(T1) Ce qu'OpenStack a fait pendant ce temps** — comparez avec la situation avant le déploiement :

```bash
openstack server list
openstack port list --network k3s-net -c "Fixed IP Addresses" -c device_owner
```

> **Q1.** Combien de pods ont été créés, et sur quels nœuds ? Combien de VM et de ports OpenStack a-t-il créés pour les héberger ? Qui a choisi le nœud de chaque pod ?

---

## 3. Découverte de services : les microservices se trouvent par leur nom

**a). (T1) Écrire un message.** Le frontal l'enregistre dans `redis-leader` :

```bash
curl -s "http://$FIP:30080/guestbook.php?cmd=set&key=guestbook&value=Bonjour,Lab08"
```

Résultat attendu :

```
{"message": "Updated"}
```

**b). (T1) Lire le message.** Le frontal le lit dans `redis-follower`, une copie de `redis-leader` :

```bash
curl -s "http://$FIP:30080/guestbook.php?cmd=get&key=guestbook"
```

Résultat attendu :

```
{"data": "Bonjour,Lab08"}
```

> Le message écrit dans un microservice (`redis-leader`) est relu dans un autre (`redis-follower`) : la réplication entre les deux est automatique.

**Comment le frontal trouve-t-il Redis ?** Voici un extrait du code PHP du frontal :

```php
$host = 'redis-leader';        // pour écrire
...
$host = 'redis-follower';      // pour lire
```

Le code ne contient **aucune adresse IP** : seulement le **nom d'un Service**. C'est le DNS du cluster (CoreDNS) qui traduit ce nom en adresse.

**c). (T2) Les Services et leurs adresses** — quelle est l'IP (`CLUSTER-IP`) de chaque Service ?

```bash
kubectl get services
```

**d).  (T2) La résolution des noms depuis un frontal** — en quelle adresse le nom `redis-leader` est-il traduit, à l'intérieur d'un pod `frontend` ? Commande de base :

```bash
kubectl exec deploy/<nom-du-deployment> -- getent hosts <nom-du-service>
```

**e). (T2) Les pods derrière un Service** — quelles IP de pods se trouvent derrière le Service `redis-follower` ? Commande de base :

```bash
kubectl get endpointslices -l kubernetes.io/service-name=<nom-du-service>
```

**f). (T1) Envoyer une dizaine de requêtes**

```bash
for i in $(seq 1 10); do curl -s -o /dev/null "http://$FIP:30080/guestbook.php?cmd=get&key=guestbook"; done
```

**g). (T2) Lire les journaux des trois frontaux**, en ne gardant que les requêtes envoyées par `curl` (les autres lignes sont des vérifications automatiques de Kubernetes) :

```bash
kubectl logs -l tier=frontend --prefix --tail=100 | grep guestbook.php
```

> Chaque ligne commence par le nom du pod qui a traité la requête : `[pod/frontend-…]`. C'est la seule information utile ici ; l'adresse qui suit est celle d'une interface interne du nœud, pas celle de votre EC2.


> **Q2.** Quelle adresse IP le nom `redis-leader` désigne-t-il : celle du pod Redis ou celle du Service ? Pourquoi est-ce important pour des microservices dont les pods changent sans cesse ? Les requêtes `curl` sont-elles toutes traitées par le même pod `frontend` ?

---

## 4. Auto-réparation : sans état et avec état

### 4.1. Un microservice sans état : le frontal

**a). (T2) Lister les pods du frontal** et noter leurs noms :

```bash
kubectl get pods -l tier=frontend
```

**b). (T2) Supprimer un pod du frontal.** Commande de base :

```bash
kubectl delete pod <nom-du-pod>
```

**c). (T2) Observer le résultat** — combien de pods `frontend` y a-t-il maintenant ? Lequel est nouveau ?

```bash
kubectl get pods -l tier=frontend
```

**d). (T2) Lire les événements du nouveau pod** — quels composants sont intervenus (colonne `From`), et dans quel ordre ? Commande de base :

```bash
kubectl describe pod <nom-du-nouveau-pod> | grep -A10 "^Events:"
```

**e). (T1) Vérifier l'application** — le message écrit en section 3 est-il toujours lisible ? (Même commande de lecture qu'en section 3.b)

### 4.2. Un microservice avec état : `redis-leader`

**f). (T2) Supprimer le pod `redis-leader`.** Le pod porte l'étiquette `role=leader` : supprimez-le **par son étiquette**, sans recopier son nom. Commande de base :

```bash
kubectl delete pod -l <étiquette>=<valeur>
```

**g). (T2) Suivre la recréation du pod**

```bash
kubectl get pods -l app=redis -w        # attendre le nouveau pod Running, puis Ctrl+C
```

**h). (T1) Relire le message**, après avoir laissé aux copies le temps de se resynchroniser :

```bash
curl -s "http://$FIP:30080/guestbook.php?cmd=get&key=guestbook"
```

> **Q3.** Dans les deux cas, qui a recréé le pod, et comment l'avez-vous vu (quel outil) ? Pourquoi la suppression d'un pod `frontend` est-elle sans conséquence, alors que celle du pod `redis-leader` fait perdre les messages ? Que faudrait-il à Redis pour conserver ses données ? 

---

## 5. Mise à l'échelle : la plateforme et l'infrastructure

### 5.1. Les métriques

**a). (T2) Consommation des nœuds** — metrics-server est inclus dans k3s :

```bash
kubectl top nodes
```

**b). (T2) Consommation des pods**

```bash
kubectl top pods
```

### 5.2. Mettre à l'échelle un seul microservice

**c). (T2) Passer le frontal à 5 réplicas**, sans toucher à Redis. Commande de base :

```bash
kubectl scale deployment <nom-du-deployment> --replicas=<nombre>
```

**d). (T2) Observer la répartition des pods** — sur quels nœuds sont les nouveaux pods ?

```bash
kubectl get pods -o wide
```

**e). (T1) Vérifier côté OpenStack** — le nombre de VM a-t-il changé ?

```bash
openstack server list
```

### 5.3. Atteindre la limite du cluster

Chaque pod `frontend` réserve 250m de CPU (un quart de vCPU).

**f). (T2) Passer le frontal à 12 réplicas** (même commande de base qu'en 5.2).

**g). (T2) Repérer les pods en attente**

```bash
kubectl get pods --field-selector=status.phase=Pending
```

**h). (T2) Comprendre pourquoi un pod attend** — que dit la fin de la description d'un pod `Pending` ? Commande de base :

```bash
kubectl describe pod <nom-du-pod> | tail -5
```

**i). (T2) Consulter les ressources réservées sur chaque nœud**

```bash
kubectl describe nodes | grep -A6 "Allocated resources"
```

### 5.4. Ajouter un nœud : le travail de la couche Infrastructure

**j). (T1) Vérifier qu'il reste assez de ressources sur l'hôte** — la nouvelle VM (`ds1G`) demande 1 vCPU, 1 Go de RAM et jusqu'à 10 Go de disque :

```bash
free -h                                   # au moins 2 Go disponibles
df -h /                                   # au moins 5 Go disponibles
openstack limits show --absolute | grep -E "max_total_(instances|cores|ram_size)|total_(instances|cores|ram)_used"
```


**k). (T1) Prévoir l'ajout d'un deuxième agent** — que va créer OpenTofu, et va-t-il modifier les VM existantes ? La variable concernée est `agent_count`. Commande de base :


```bash
cd ~/lab08-tofu
tofu plan -var <variable>=<valeur>
```

**l). (T1) Appliquer l'ajout** (même option qu'avec `tofu plan`). Commande de base :

```bash
tofu apply -var <variable>=<valeur>
```

**m). (T2) Suivre l'arrivée du nouveau nœud**

```bash
kubectl get nodes -w                 # attendre k3s-agent-2 Ready (10 à 15 min), puis Ctrl+C
```

**n). (T2) Observer les pods du frontal** — que sont devenus les pods `Pending` ?

```bash
kubectl get pods -l tier=frontend -o wide
```


> **Q4.** Avant l'ajout du nœud, pourquoi certains pods étaient-ils `Pending` ? Que sont-ils devenus après l'arrivée de `k3s-agent-2`, et qui les y a placés ? Kubernetes a-t-il pu créer une VM tout seul ? Complétez : « Kubernetes met à l'échelle les ……, OpenStack (via OpenTofu) met à l'échelle les …… ».
>

**(T2) Revenir à 3 réplicas** (même commande de base qu'en 5.2).

---
## 6. Mise à jour sans coupure d'un seul microservice

**a). (T1) Lancer une boucle de requêtes**, et la laisser tourner pendant toute la section :

```bash
while true; do
  curl -s -o /dev/null -w "%{http_code} " --max-time 1 "http://$FIP:30080/guestbook.php?cmd=get&key=guestbook"
  sleep 0.3
done
```

> Chaque requête réussie affiche `200`. Un échec afficherait `000` ou `5xx`.

**b). (T2) Mettre à jour la configuration du frontal** — ajoutez la variable d'environnement `APP_VERSION=v2` au Deployment `frontend`. Commande de base :

```bash
kubectl set env deployment/<nom-du-deployment> <VARIABLE>=<valeur>
```

> La variable `APP_VERSION` est bien ajoutée aux nouveaux pods, mais le programme PHP du frontal ne s'en sert pas : les réponses de l'application restent identiques. Pour Kubernetes, en revanche, toute modification du **template des pods** (variable, image…) est une **nouvelle version** du Deployment : il la déploie exactement comme il déploierait une nouvelle image (`kubectl set image`). Changer le nombre de réplicas, lui, ne crée pas de nouvelle version.

**c). (T2) Suivre le remplacement des pods**

```bash
kubectl rollout status deployment/frontend
```

**d). (T2) Comparer les versions du frontal** — combien de ReplicaSets existent, et combien de pods compte chacun ?

```bash
kubectl get replicasets -l tier=frontend
```

**e). (T2) Vérifier les autres microservices** — les pods Redis ont-ils été remplacés (regardez leur `AGE`) ?

```bash
kubectl get pods -l app=redis
```

**f). (T1) Arrêter la boucle** avec `Ctrl+C`.

> **Q5.** Avez-vous vu un code autre que `200` pendant la mise à jour ? Combien de pods `frontend` ont été remplacés, et dans quel ordre ? Les pods Redis ont-ils été touchés ? Comparez avec OpenStack : comment mettriez-vous à jour une application installée dans une VM Nova, sans coupure ?

---
## 7. Synthèse

Complétez ce tableau à partir de vos observations :

| Capacité | Qui s'en charge (Kubernetes / OpenStack / OpenTofu) | Comment l'avez-vous observée ? |
|---|---|---|
| Choisir le nœud d'un pod | | |
| Joindre un microservice par son nom | | |
| Recréer un pod supprimé | | |
| Conserver les données d'une base après le redémarrage de son pod | | |
| Ajouter des pods | | |
| Ajouter une VM au cluster | | |
| Mettre à jour un service sans coupure | | |
| Rendre l'application joignable depuis l'extérieur | | |

---

## 8. Nettoyage (obligatoire)

**a). (T2) Supprimer l'application**

```bash
kubectl delete -f ~/guestbook.yaml
```

**b). (T2) Quitter le serveur**

```bash
exit
```

**c). (T1) Recharger les variables**

```bash
export OS_CLOUD=demo
source ~/lab08.env
```

**d). (T1) Oublier les clés d'hôte des VM**

```bash
ssh-keygen -R $FIP
ssh-keygen -R $AGENT_IP
```

**e). (T1) Détruire l'infrastructure**

```bash
cd ~/lab08-tofu && tofu destroy
```

> `tofu destroy` supprime tout ce qui figure dans l'état d'OpenTofu, y compris `k3s-agent-2` ajouté en section 5.

**f). (T1) Vérifier qu'il ne reste rien**

```bash
openstack server list
openstack floating ip list
openstack network list
```

**g). (T1) Supprimer le fichier d'adresses**

```bash
rm -f ~/lab08.env
```

