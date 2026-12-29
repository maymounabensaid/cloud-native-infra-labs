# Lab 10 — Exploiter une application : mises à jour, pannes et observabilité

## Objectifs

À la fin de ce lab, vous saurez :

- mettre à jour une application **sans coupure** pour ses utilisateurs ;
- diagnostiquer une **version défectueuse** (état des pods, journaux) et revenir à la version précédente ;
- déployer **Prometheus** et **Grafana** dans le cluster, et mesurer l'application **et** les nœuds ;
- lire et écrire quelques requêtes **PromQL**, et interpréter un tableau de bord ;
- détecter grâce aux métriques une panne que Kubernetes **ne voit pas** ;
- distinguer ce que montrent l'**état des pods**, les **journaux** et les **métriques**.

> Au Lab 09, votre code est arrivé jusqu'au cluster. Ici, l'application est en service : il faut la faire évoluer, savoir si elle va bien, et réagir quand elle va mal.

## Le scénario : quatre versions de `lab09-app`

Vous continuez avec l'application du Lab 09. Chaque version crée une situation différente :

| Version | Ce qui change | Ce que vous allez observer |
| --- | --- | --- |
| v1 | version du Lab 09, déjà déployée | le point de départ |
| v2 | compte ses requêtes et les publie sur `/metrics` | une mise à jour sans coupure |
| v3 | plante au démarrage | Kubernetes **bloque** la mise à jour |
| v4 | démarre, mais 30 % des requêtes échouent | Kubernetes **ne voit rien** : seules les métriques le montrent |

## Les outils d'observation

| Outil | Rôle | Où |
| --- | --- | --- |
| **node-exporter** | mesure la VM (CPU, mémoire, disque) | un pod par nœud, port 9100 |
| **Prometheus** | lit les métriques de chaque cible toutes les 5 s, les stocke, évalue les alertes | `k3s-server`, NodePort 30900 |
| **Grafana** | affiche les données de Prometheus en graphiques | `k3s-server`, NodePort 30300 |

## Organisation : quatre terminaux

| Terminal | Où                                           | Pour quoi                                                 |
| -------- | -------------------------------------------- | --------------------------------------------------------- |
| **T1**   | sur l'EC2                                    | commandes `openstack`, boucle de requêtes                 |
| **T2**   | sur le serveur k3s (`ssh $FIP`)              | commandes `kubectl`                                       |
| **T3**   | sur la VM de build (`ssh -J $FIP $BUILD_IP`) | commandes `docker`, construction des images               |
| **T4**   | sur **votre PC**                             | tunnel SSH vers Prometheus et Grafana, dans le navigateur |

> Dans chaque bloc de commandes, l'en-tête **(T1)**, **(T2)**, **(T3)** ou **(T4)** indique le terminal à utiliser. Les adresses `$FIP`, `$AGENT_IP` et `$BUILD_IP` viennent du fichier `~/lab09.env`, créé au Lab 09 : elles n'existent que sur l'EC2 (T1).

## Parcours du lab

| Section                                      | Couche                     | Où                  |
| -------------------------------------------- | -------------------------- | ------------------- |
| 1. Vérifier l'environnement                  | Infrastructure, Plateforme | T1, T2, T3          |
| 2. Mise à jour sans coupure                  | Exploitation               | T1, T2, T3          |
| 3. Une version défectueuse                   | Exploitation               | T1, T2, T3          |
| 4. Prometheus : collecter les métriques      | Exploitation               | T1, T2, T4, Horizon |
| 5. Grafana : visualiser                      | Exploitation               | T4                  |
| 6. Une panne que Kubernetes ne voit pas      | Exploitation               | T1, T2, T3, T4      |
| 7. Synthèse                                  | —                          | —                   |
| 8. Nettoyage                                 | Infrastructure             | T2, T3, T4, T1      |

---

## 1. Vérifier l'environnement (couches Infrastructure et Plateforme)

> **Étapes :**
> - **1.1** (T1) Redémarrer les trois VM du Lab 09.
> - **1.2** (T2, T3) Ouvrir les terminaux.
> - **1.3** (T1, T2, T3) Vérifier que tout fonctionne.
> - **1.4** (T2) Lancer l'installation de Prometheus et Grafana.

Ce lab utilise directement les ressources du Lab 09 : le cluster k3s, la VM `build-vm`, le registre et l'application en version 1.

> ⚠️ Exécutez d'abord **`restore_after_reboot.sh`** (dossier [`common/`](../common/)), mais **pas `purge_all.sh`** : il supprimerait votre cluster.

### 1.1. (T1) Redémarrer les trois VM

```bash
export OS_CLOUD=demo && source ~/lab09.env
for vm in k3s-server k3s-agent-1 build-vm; do openstack server reboot --hard --wait $vm; done
```

> Attendez quelques minutes que les VM démarrent et que k3s soit prêt.

### 1.2. Ouvrir les terminaux

**(T2) Se connecter au serveur**

```bash
source ~/lab09.env && ssh $FIP
```

**(T3) Se connecter à `build-vm`**

```bash
source ~/lab09.env && ssh -J $FIP $BUILD_IP
```

### 1.3. À vous : vérifier que tout fonctionne

Les commandes ne sont pas fournies : vous les avez toutes utilisées au Lab 09.

| Où | À vérifier | Résultat attendu |
| --- | --- | --- |
| T1 | les VM | 3 VM `ACTIVE` |
| T2 | les nœuds du cluster | 2 nœuds `Ready` |
| T2 | les pods de l'application | 3 pods `Running` |
| T3 | les étiquettes de l'image `lab09-app` dans le registre | `v1` |
| T1 | l'application, avec `curl` | `"version": "1.0"` |

> Si le registre ne connaît pas `lab09-app`, le volume n'est pas monté. Dans T3 : `sudo mount /dev/vdb /srv/registry && docker restart registry`.

### 1.4. (T2) Lancer l'installation de Prometheus et Grafana

```bash
wget -q https://raw.githubusercontent.com/maymounabensaid/cloud-native-infra-labs/main/lab10/k8s/monitoring.yaml -O ~/monitoring.yaml
kubectl apply -f ~/monitoring.yaml
```

Le téléchargement des images prend plusieurs minutes. **N'attendez pas** : passez à la section 2. Vous retrouverez Prometheus et Grafana aux sections 4 et 5 ; entre-temps, Prometheus enregistre vos mises à jour.

---

## 2. Mise à jour sans coupure (couche Exploitation)

> **Étapes :**
> - **2.1** (T2) Lire les champs du manifest qui protègent les mises à jour.
> - **2.2** (T1) Lancer la boucle de requêtes, et la laisser tourner.
> - **2.3** (T3) Récupérer, construire et pousser la v2, qui expose des métriques.
> - **2.4** (T2) Déployer la v2 et noter la raison du changement.
> - **2.5** (T2) Suivre le remplacement des pods et comparer les ReplicaSets.
> - **2.6** (T1) Observer la boucle pendant la mise à jour.

### 2.1. (T2) Lire les champs du manifest qui protègent les mises à jour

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

### 2.2. (T1) Lancer une boucle de requêtes

Laissez-la tourner pendant toute la section. Elle affiche la version qui répond, ou `ERREUR` :

```bash
while true; do
  V=$(curl -s --max-time 1 http://$FIP:30090/ | grep -oE '"version": "[^"]+"' | cut -d'"' -f4)
  echo -n "${V:-ERREUR} "
  sleep 0.3
done
```

### 2.3. (T3) Produire la version 2, qui expose des métriques

**(T3) Récupérer la v2 et voir ce qui change**

```bash
cd ~/app
wget -q https://raw.githubusercontent.com/maymounabensaid/cloud-native-infra-labs/main/lab10/app/app_v2.py -O app_v2.py
grep -nE "^VERSION|^TAUX_ERREUR|/metrics|REQUETES" app_v2.py
cp app_v2.py app.py
```

> La v2 compte ses requêtes et publie ces compteurs sur une nouvelle route, `/metrics`.

**(T3) Construire et publier l'image**

```bash
docker build -t localhost:5000/lab09-app:v2 .
docker push localhost:5000/lab09-app:v2
```

### 2.4. (T2) Déployer la v2 et noter la raison du changement

**(T2) Indiquer l'adresse du registre**

```bash
export REG=<IP de build-vm>:5000            # valeur de $BUILD_IP, lue dans ~/lab09.env sur l'EC2
```

**(T2) Mettre à jour l'image**

```bash
kubectl set image deployment/lab09-app web=$REG/lab09-app:v2
kubectl annotate deployment/lab09-app kubernetes.io/change-cause="v2 : nouvelle version" --overwrite
```

### 2.5. (T2) Suivre le remplacement des pods

```bash
kubectl rollout status deployment/lab09-app
kubectl get replicasets -l app=lab09-app
```

### 2.6. (T1) Observer la boucle

Observez la boucle pendant la mise à jour, puis laissez-la tourner.

> **Q1.** La boucle a-t-elle affiché `ERREUR` ? Pendant combien de temps les versions `1.0` et `2.0` ont-elles répondu en même temps ? Quel est le rôle de `maxUnavailable: 0` et de la `readinessProbe` ? Comparez avec OpenStack : comment mettriez-vous à jour sans coupure une application installée dans une VM Nova ?

---

## 3. Une version défectueuse : diagnostiquer et revenir en arrière (couche Exploitation)

> **Étapes :**
> - **3.1** (T3) Produire, construire et pousser une v3 qui plante.
> - **3.2** (T2) Déployer la v3 et attendre le message d'échec (environ 90 s).
> - **3.3** (T1) Observer la boucle : quelle version répond ?
> - **3.4** (T2) Diagnostiquer : le symptôme (`get pods`), puis la cause (`logs --previous`).
> - **3.5** (T2) Consulter l'historique et revenir à la v2 (`rollout undo`).
> - **3.6** (T1) Laisser tourner la boucle.

### 3.1. (T3) Produire une version 3 qui plante au démarrage

```bash
cd ~/app
sed -i 's/^VERSION = .*/VERSION = "3.0"\nraise RuntimeError("bug introduit dans la v3")/' app.py
docker build -t localhost:5000/lab09-app:v3 .
docker push localhost:5000/lab09-app:v3
curl -s http://localhost:5000/v2/lab09-app/tags/list      # attendu : v1, v2 et v3
```

### 3.2. (T2) Déployer la v3, puis suivre la mise à jour

```bash
echo "REG=$REG"
kubectl set image deployment/lab09-app web=$REG/lab09-app:v3
kubectl annotate deployment/lab09-app kubernetes.io/change-cause="v3 : nouvelle version" --overwrite
kubectl rollout status deployment/lab09-app     # attendez le message d'erreur (environ 90 s)
```

> Le message `error: deployment "lab09-app" exceeded its progress deadline` est **attendu** : Kubernetes déclare la mise à jour en échec, car aucun nouveau pod n'est devenu disponible en 90 s.

### 3.3. (T1) Observer la boucle

Quelle version répond ? Y a-t-il des `ERREUR` ?

### 3.4. (T2) Diagnostiquer : le symptôme, puis la cause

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

### 3.5. (T2) Consulter l'historique, puis revenir à la version précédente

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

### 3.6. (T1) Laisser tourner la boucle

N'arrêtez pas la boucle : elle produit le trafic mesuré dans les sections suivantes.

> **Q2.** Pourquoi les utilisateurs n'ont-ils jamais vu la v3 ? Quelle commande vous a montré le **symptôme**, et laquelle la **cause** exacte de la panne ? Kubernetes est-il revenu en arrière tout seul après le message d'erreur ?
>
> **Q3.** Dans `rollout history`, d'où vient le texte de la colonne `CHANGE-CAUSE` ? Imaginez qu'un collègue ait déployé la v3 un vendredi soir, sans annotation : le cluster peut-il dire **qui** l'a déployée et **pourquoi** ? Que manque-t-il ?

---

## 4. Prometheus : collecter les métriques (couche Exploitation)

> **Étapes :**
> - **4.1** (T2) Vérifier les pods de supervision.
> - **4.2** (T2) Lire les métriques brutes de l'application.
> - **4.3** (T4) Ouvrir Prometheus dans le navigateur.
> - **4.4** (T4, T2, T1) Examiner les cibles : l'une d'elles est `DOWN`.
> - **4.5** (Horizon) Corriger la cause.
> - **4.6** (T4) Écrire ses premières requêtes.

### 4.1. (T2) Vérifier les pods de supervision

```bash
kubectl get pods -n monitoring -o wide      # attendu : 4 pods Running
```

### 4.2. (T2) Lire les métriques brutes de l'application

```bash
for i in 1 2 3; do curl -s http://localhost:30090/metrics; echo; done
```

> **Q4.** Que contient chaque ligne : nom, étiquettes, valeur ? Pourquoi la valeur change-t-elle d'un appel à l'autre, parfois en diminuant, alors qu'un compteur ne fait qu'augmenter ?

### 4.3. (T4) Ouvrir Prometheus dans le navigateur

L'IP flottante n'est joignable que depuis l'EC2 : on passe par un tunnel SSH. Sur **votre PC**, en remplaçant `<FIP>` par la valeur de `$FIP` lue dans T1 :

```bash
ssh -L 9090:<FIP>:30900 -L 3000:<FIP>:30300 devstack
```

Laissez ce terminal ouvert, puis allez sur **http://localhost:9090**.

> `devstack` est le nom défini dans [ssh-setup.md](../common/ssh-setup.md).

### 4.4. Examiner les cibles

Dans Prometheus : **Status → Target health**.

| Groupe | Cibles attendues |
| --- | --- |
| `lab09-app` | 3 pods `UP` |
| `noeuds` | 2 nœuds : un `UP`, **un `DOWN`** |

> **Q5.** Personne n'a donné les adresses des pods à Prometheus. Comment les connaît-il ? (Indice : `grep -A3 kubernetes_sd ~/monitoring.yaml`.) Que se passera-t-il à la prochaine mise à jour, quand les pods changeront d'adresse ?

**Trouver la cause de la cible `DOWN`** : lisez son message d'erreur, puis comparez avec l'état des pods et les règles du groupe de sécurité.

**(T2)**

```bash
kubectl get pods -n monitoring -l app=node-exporter -o wide
```

**(T1)** Ouvrez un nouveau terminal sur l'EC2 si la boucle occupe T1 :

```bash
export OS_CLOUD=demo
openstack security group rule list k3s-sg
```

> **Q6.** Le pod node-exporter de l'agent est-il en panne ? Quel est le port utilisé, et quelle couche bloque le trafic ? Pourquoi la cible du serveur est-elle `UP` ?

### 4.5. (Horizon) Corriger la cause

Ajoutez une règle au groupe **`k3s-sg`** :

| Champ | Valeur |
| --- | --- |
| Rule | Custom TCP Rule |
| Direction | Ingress |
| Port | `9100` |
| Remote | **Security Group** : `k3s-sg` |
| Ether Type | IPv4 |

Rechargez la page des cibles : les deux nœuds doivent être `UP`.

> **Q7.** `k3s-sg` a été créé par OpenTofu, et vous venez de le modifier à la main. Où faudrait-il écrire cette règle pour qu'elle existe à la prochaine création du cluster ?

### 4.6. (T4) Écrire ses premières requêtes

Dans l'onglet **Query**, exécutez ces requêtes une par une (vue **Table**, puis **Graph**) :

| Question | Requête PromQL |
| --- | --- |
| Quelles cibles répondent ? | `up` |
| Combien de requêtes, par pod ? | `http_requests_total` |
| Combien de requêtes par seconde ? | `sum(rate(http_requests_total[1m]))` |
| Et par version ? | `sum by (version) (rate(http_requests_total[1m]))` |

> `rate(...[1m])` transforme un compteur en **vitesse** : l'augmentation par seconde, calculée sur la dernière minute.

---

## 5. Grafana : visualiser (couche Exploitation)

> **Étapes :**
> - **5.1** (T4) Se connecter à Grafana.
> - **5.2** (T4) Lire le tableau de bord.
> - **5.3** (T4) Ajouter un graphique (facultatif).

### 5.1. (T4) Se connecter

Ouvrez **http://localhost:3000** : utilisateur `admin`, mot de passe `lab10`. Puis **Dashboards → Lab 10 - Vue d'ensemble**.

### 5.2. (T4) Lire le tableau de bord

Réglez la période (en haut à droite) pour voir le début de la séance.

> **Q8.** Retrouvez sur les graphiques le passage à la v2, puis la tentative de v3. Pourquoi la v1 n'apparaît-elle pas dans « requêtes par seconde », alors qu'elle répondait aux utilisateurs ? Quels graphiques décrivent la couche Applicative, et lesquels la couche Infrastructure ?

### 5.3. (T4) Ajouter un graphique (facultatif)

Passez le tableau de bord en mode édition, ajoutez une visualisation avec la source **Prometheus**, et donnez-lui le titre `Taux d'erreur`, l'unité **Percent (0.0-1.0)** et cette requête (éditeur en mode **Code**) :

```text
sum(rate(http_requests_total{code="500"}[1m])) / sum(rate(http_requests_total[1m]))
```

> Il doit afficher 0 % pour l'instant. Si vous passez cette étape, exécutez la même requête dans Prometheus à la section 6.

---

## 6. Une panne que Kubernetes ne voit pas (couche Exploitation)

> **Étapes :**
> - **6.1** (T3) Produire une v4 dont une partie des requêtes échoue.
> - **6.2** (T2) La déployer.
> - **6.3** (T1, T2) Vérifier avec les outils habituels.
> - **6.4** (T4) Vérifier avec les métriques et les alertes.
> - **6.5** (T2) Trouver la cause dans les journaux.
> - **6.6** (T2, T4, T1) Revenir en arrière, confirmer le rétablissement, arrêter la boucle.

### 6.1. (T3) Produire la version 4

```bash
cd ~/app
cp app_v2.py app.py
sed -i 's/^VERSION = .*/VERSION = "4.0"/; s/^TAUX_ERREUR = [0-9.]*/TAUX_ERREUR = 0.3/' app.py
grep -nE "^VERSION|^TAUX_ERREUR" app.py          # attendu : "4.0" et 0.3
docker build -t localhost:5000/lab09-app:v4 .
docker push localhost:5000/lab09-app:v4
```

### 6.2. (T2) Déployer la v4

```bash
kubectl set image deployment/lab09-app web=$REG/lab09-app:v4
kubectl annotate deployment/lab09-app kubernetes.io/change-cause="v4 : nouvelle version" --overwrite
kubectl rollout status deployment/lab09-app
```

### 6.3. Vérifier avec les outils habituels

**(T2)**

```bash
kubectl get pods -l app=lab09-app
```

**(T1)** Regardez la boucle : affiche-t-elle `ERREUR` ?

> Tout semble normal : mise à jour réussie, 3 pods `Running`, et la boucle affiche `4.0`. Elle ne lit que le numéro de version, pas le code HTTP.

### 6.4. (T4) Vérifier avec les métriques et les alertes

Attendez une à deux minutes, puis regardez :

- dans **Grafana** (ou Prometheus) : le taux d'erreur ;
- dans **Prometheus → Alerts** : l'alerte `TauxErreurEleve`, qui passe de `Pending` à `Firing`.

> **Q9.** Quel est le taux d'erreur mesuré ? Pourquoi Kubernetes a-t-il bloqué la v3 mais accepté la v4 ? (Indice : que vérifie la `readinessProbe` ?)
>
> **Q10.** À quoi sert le délai `for: 30s` de l'alerte ? (Indice : `grep -B2 -A4 "for: 30s" ~/monitoring.yaml`.)

### 6.5. (T2) Trouver la cause dans les journaux

```bash
kubectl logs -l app=lab09-app --prefix --tail=50 | grep ERREUR
```

> Les **métriques** disent qu'il y a un problème et depuis quand. Les **journaux** disent pourquoi.

### 6.6. Revenir en arrière et confirmer le rétablissement

**(T2)**

```bash
kubectl rollout undo deployment/lab09-app
kubectl rollout status deployment/lab09-app
```

**(T4)** Attendez que le taux d'erreur revienne à 0 % et que l'alerte disparaisse.

**(T1)** Arrêtez la boucle avec `Ctrl+C`.

> **Q11.** Combien de temps s'est écoulé entre le déploiement de la v4 et l'alerte ? Qui a décidé de revenir en arrière : Kubernetes, Prometheus ou vous ? Que faudrait-il pour que ce soit automatique ?

---

## 7. Synthèse

Complétez ce tableau à partir de vos observations :

| Capacité | Qui s'en charge (OpenStack / Kubernetes / Prometheus / Grafana / vous) | Comment l'avez-vous observée ? |
| --- | --- | --- |
| Remplacer les pods sans coupure | | |
| Empêcher la v3 de recevoir du trafic | | |
| Trouver la cause d'une panne | | |
| Revenir à la version précédente | | |
| Savoir qui a déployé quoi, et pourquoi | | |
| Trouver automatiquement les pods à mesurer | | |
| Autoriser la lecture des métriques entre les nœuds | | |
| Afficher l'évolution des mesures dans le temps | | |
| Détecter les erreurs de la v4 | | |

> **Q12.** Comparez les pannes v3 et v4 : laquelle est la plus dangereuse pour les utilisateurs, et pourquoi ? Pour chacune, quel outil vous a alerté, et lequel a donné la cause ?

---

## 8. Nettoyage (obligatoire)

Ce nettoyage supprime les ressources des Labs 09 **et** 10.

> **Étapes :**
> - **8.1** (T2) Supprimer l'application et la supervision, puis quitter le serveur ; (T3) quitter `build-vm` ; (T4) fermer le tunnel.
> - **8.2** (T1) Supprimer d'abord ce qu'OpenTofu ne connaît pas : `build-vm`, `registry-vol`, `build-sg`.
> - **8.3** (T1) Oublier les clés d'hôte, puis `tofu destroy`.
> - **8.4** (T1) Vérifier qu'il ne reste rien, et supprimer `~/lab09.env`.

### 8.1. Supprimer l'application et quitter les VM

**(T2) Supprimer l'application et la supervision, puis quitter le serveur**

```bash
kubectl delete -f ~/lab09-app.yaml
kubectl delete -f ~/monitoring.yaml
exit
```

**(T3) Quitter build-vm** : `exit`.

**(T4) Fermer le tunnel** : `exit`.

### 8.2. (T1) Supprimer d'abord ce qu'OpenTofu ne connaît pas

`build-vm`, son volume et son groupe de sécurité :

```bash
export OS_CLOUD=demo && source ~/lab09.env
openstack server delete build-vm --wait
openstack volume delete registry-vol
openstack security group delete build-sg
```

### 8.3. (T1) Détruire l'infrastructure du cluster

```bash
ssh-keygen -R $FIP; ssh-keygen -R $AGENT_IP; ssh-keygen -R $BUILD_IP
cd ~/lab09-tofu && tofu destroy
```

### 8.4. (T1) Vérifier qu'il ne reste rien, et supprimer le fichier d'adresses

```bash
openstack server list
openstack volume list
openstack network list
rm -f ~/lab09.env
```
