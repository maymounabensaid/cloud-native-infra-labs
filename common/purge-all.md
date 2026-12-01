# Commun — Repartir d'un DevStack propre

Chaque TP suppose que les ressources créées lors des TP précédents ont été supprimées. Si une étape de nettoyage a été oubliée ou a échoué, les ressources restantes peuvent provoquer des erreurs au TP suivant : noms déjà utilisés, adresses IP déjà prises, mémoire ou quotas occupés par des instances oubliées.

`purge_all.sh` supprime toutes les ressources créées par les TP et conserve uniquement ce que DevStack a créé lui-même (les réseaux `public`, `private` et `shared`, `router1`, les groupes de sécurité par défaut et les gabarits), ainsi que l'image `ubuntu-24.04` utilisée à partir du Lab 07. Il remplace les scripts de nettoyage de chaque TP quand vous n'êtes pas sûr de ce qui reste.

Suivez cette procédure au début de chaque TP, **après** [restore-after-reboot.md](restore-after-reboot.md) si votre instance EC2 a été arrêtée.

> Le script supprime les ressources définitivement. Ne le lancez pas au milieu d'un TP dont vous avez encore besoin des ressources.

## 1. Récupérer le script

Sur votre instance EC2 :

```bash
cd ~
wget -O purge_all.sh https://raw.githubusercontent.com/maymounabensaid/cloud-native-infra-labs/main/common/purge_all.sh
chmod +x purge_all.sh     # rendre le script exécutable
```

> `-O` écrase la copie précédente : relancer ces commandes récupère la dernière version du script.

## 2. Purger l'environnement

```bash
~/purge_all.sh --yes
```

## 3. Vérifier le résultat

```bash
source ~/devstack/openrc admin admin
openstack server list --all-projects
openstack floating ip list
openstack router list
openstack network list
openstack volume list --all-projects
```

Seules les ressources créées par DevStack lui-même doivent apparaître (réseaux `public`, `private` et `shared`, `router1`). S'il reste quelque chose, relancez `~/purge_all.sh` : certaines ressources ne peuvent être supprimées qu'une fois les ressources qui en dépendent supprimées (par exemple un réseau encore utilisé par une instance).

