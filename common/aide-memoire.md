# Aide-mémoire des commandes

Commandes utiles pour tous les TP, regroupées par service. Remplacez les valeurs entre `< >` par les vôtres.

## Options générales

| Action                          | Commande                                                                                    |
| ------------------------------- | ------------------------------------------------------------------------------------------- |
| Aide sur une commande           | `openstack help <commande>` (ex. `openstack help server create`)                            |
| Récupérer une seule valeur      | ajouter `-f value -c <colonne>` (ex. `openstack server show <instance> -f value -c status`) |
| Attendre la fin d'une opération | ajouter `--wait` (création, suppression d'une instance)                                     |
| Voir les requêtes HTTP envoyées | ajouter `--debug`                                                                           |

## Identité (Keystone)

| Action | Commande |
|---|---|
| Charger une identité avec `openrc` | `source ~/devstack/openrc <utilisateur> <projet>` (ex. `admin admin`, `demo demo`) |
| Choisir un profil de `clouds.yaml` | `export OS_CLOUD=<profil>`, ou `--os-cloud <profil>` pour une seule commande |
| Vider les variables `openrc` | `unset $(env \| grep ^OS_ \| cut -d= -f1)` |
| Obtenir un jeton | `openstack token issue` |
| Catalogue / endpoints | `openstack catalog list` / `openstack endpoint list --interface public` |
| Projets / utilisateurs / rôles | `openstack project list` / `openstack user list` / `openstack role list` |
| Créer un projet / un utilisateur | `openstack project create --domain Default <projet>` / `openstack user create --domain Default --project <projet> --password '<mdp>' <utilisateur>` |
| Attribuer / retirer un rôle | `openstack role add --project <projet> --user <utilisateur> <role>` / `openstack role remove ...` |
| Voir les attributions | `openstack role assignment list --names` (ajouter `--effective` pour inclure les groupes) |
| Groupes | `openstack group create <groupe>` / `openstack group add user <groupe> <utilisateur>` |

## Calcul (Nova)

### Instances

| Action | Commande |
|---|---|
| Lister / détails | `openstack server list` (admin : `--all-projects`) / `openstack server show <instance>` |
| Créer | `openstack server create <instance> --image <image> --flavor <gabarit> --network <reseau> --key-name <cle> --security-group <groupe> --wait` |
| Supprimer | `openstack server delete --wait <instance>` |
| Arrêter / démarrer | `openstack server stop <instance>` / `openstack server start <instance>` |
| Redémarrer | `openstack server reboot --soft <instance>` / `--hard` |
| Pause / reprise (mémoire conservée) | `openstack server pause <instance>` / `openstack server unpause <instance>` |
| Suspendre / reprendre (état sur disque) | `openstack server suspend <instance>` / `openstack server resume <instance>` |
| Mettre de côté / restaurer | `openstack server shelve <instance>` / `openstack server unshelve <instance>` |
| Redimensionner | `openstack server resize --flavor <gabarit> <instance>`, puis `openstack server resize confirm <instance>` (ou `revert`) |
| Journal de démarrage | `openstack console log show <instance>` |

### Gabarits et services

| Action | Commande |
|---|---|
| Lister / créer un gabarit | `openstack flavor list` / `openstack flavor create --vcpus <n> --ram <Mo> --disk <Go> <gabarit>` |
| Services de calcul / hyperviseurs | `openstack compute service list` / `openstack hypervisor list` |

## Images (Glance)

| Action | Commande |
|---|---|
| Lister / détails | `openstack image list` / `openstack image show <image>` |
| Importer une image | `openstack image create --disk-format qcow2 --container-format bare --file <fichier> <image>` |
| Créer une image à partir d'une instance | `openstack server image create --name <image> <instance>` |
| Partager une image avec un projet | `openstack image set --shared <image>` puis `openstack image add project <image> <projet>` |
| Supprimer | `openstack image delete <image>` |

## Stockage bloc (Cinder)

| Action | Commande |
|---|---|
| Services de stockage | `openstack volume service list` |
| Lister / détails | `openstack volume list` / `openstack volume show <volume>` |
| Créer un volume | `openstack volume create --size <Go> <volume>` |
| Attacher / détacher | `openstack server add volume <instance> <volume>` / `openstack server remove volume <instance> <volume>` |
| Instantané (snapshot) | `openstack volume snapshot create --volume <volume> <snapshot>` / `openstack volume snapshot list` |
| Volume à partir d'un instantané | `openstack volume create --snapshot <snapshot> --size <Go> <volume>` |
| Sauvegarde (vers Swift) | `openstack volume backup create --name <sauvegarde> <volume>` / `openstack volume backup list` |
| Restaurer une sauvegarde | `openstack volume backup restore <sauvegarde> <volume>` |
| Supprimer | `openstack volume delete <volume>` |

## Stockage objet (Swift)

| Action | Commande |
|---|---|
| Compte du projet | `openstack object store account show` |
| Conteneurs | `openstack container list` / `openstack container create <conteneur>` |
| Envoyer / lister des objets | `openstack object create <conteneur> <fichier>` / `openstack object list <conteneur>` |
| Télécharger un objet | `openstack object save <conteneur> <objet>` |
| Supprimer | `openstack object delete <conteneur> <objet>` / `openstack container delete --recursive <conteneur>` |

## Réseau (Neutron)

### Explorer

| Action | Commande |
|---|---|
| Agents réseau (admin uniquement) | `openstack network agent list` |
| Réseaux / réseaux externes | `openstack network list` / `openstack network list --external` |
| Détails d'un réseau | `openstack network show <reseau>` |
| Sous-réseaux / détails | `openstack subnet list` / `openstack subnet show <sous-reseau>` |
| Routeurs / détails | `openstack router list` / `openstack router show <routeur>` |
| Ports d'un réseau / d'un routeur | `openstack port list --network <reseau> --long` / `openstack port list --router <routeur> --long` |

### Construire la topologie

| Action | Commande |
|---|---|
| Créer un réseau / un sous-réseau | `openstack network create <reseau>` / `openstack subnet create <sous-reseau> --network <reseau> --subnet-range <cidr> --gateway <ip> --allocation-pool start=<ip>,end=<ip> --dns-nameserver <ip> --dhcp` |
| Routeur + passerelle externe | `openstack router create <routeur>` / `openstack router set <routeur> --external-gateway public` |
| Relier / détacher un sous-réseau | `openstack router add subnet <routeur> <sous-reseau>` / `openstack router remove subnet <routeur> <sous-reseau>` |
| Port avec une adresse IP choisie | `openstack port create <port> --network <reseau> --fixed-ip subnet=<sous-reseau>,ip-address=<ip>` |
| Paire de clés | `openstack keypair create <cle> > <cle>.pem` (puis `chmod 400 <cle>.pem`) ou `openstack keypair create --public-key <fichier.pub> <cle>` |
| IP flottante | `openstack floating ip create public` / `openstack server add floating ip <instance> <ip-flottante>` |

### Groupes de sécurité

| Action | Commande |
|---|---|
| Lister les groupes / les règles | `openstack security group list` / `openstack security group rule list <groupe>` |
| Créer un groupe / une règle | `openstack security group create <groupe>` / `openstack security group rule create <groupe> --ingress --protocol <proto> --dst-port <port> --remote-ip <cidr>` (ou `--remote-group <groupe>`) |
| Associer un groupe | `openstack server add security group <instance> <groupe>` / `openstack port set <port> --security-group <groupe>` |

## Kubernetes (k3s)

| Action | Commande |
|---|---|
| Nœuds du cluster | `kubectl get nodes -o wide` |
| Appliquer / supprimer un manifest | `kubectl apply -f <fichier.yaml>` / `kubectl delete -f <fichier.yaml>` |
| Pods / Deployments / Services | `kubectl get pods -o wide` / `kubectl get deployments` / `kubectl get svc` |
| Détails et événements d'un objet | `kubectl describe <type> <nom>` (ex. `kubectl describe pod <pod>`) |
| Journaux d'un pod | `kubectl logs <pod>` |
| Mettre à l'échelle | `kubectl scale deployment <deployment> --replicas=<n>` |
| Mise à jour progressive | `kubectl set image deployment/<deployment> <conteneur>=<image>` puis `kubectl rollout status deployment/<deployment>` |
| Revenir à la version précédente | `kubectl rollout undo deployment/<deployment>` |
| Consommation CPU / mémoire | `kubectl top nodes` / `kubectl top pods` |
| Événements récents | `kubectl get events --sort-by=.lastTimestamp` |

## Diagnostic de DevStack

| Action | Commande |
|---|---|
| État des services DevStack | `sudo systemctl list-units 'devstack@*' --all --no-pager` |
| Journaux d'un service | `sudo journalctl -u <unite> -n 50 --no-pager` (ex. `devstack@n-cpu.service`) |
| Redémarrer un service / tous les services | `sudo systemctl restart <unite>` / `sudo systemctl restart 'devstack@*'` |
| Après un redémarrage de l'EC2 | `~/restore_after_reboot.sh` (voir [restore-after-reboot.md](restore-after-reboot.md)) |
| Repartir d'un DevStack propre | `~/purge_all.sh --yes` (voir [purge-all.md](purge-all.md)) |