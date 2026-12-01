# Commun — Après un redémarrage de l'EC2

DevStack configure certains éléments **uniquement à l'exécution**, sans les enregistrer : ils sont perdus quand votre instance EC2 est arrêtée puis redémarrée. Ce dossier fournit un script qui les rétablit, pour **tous les TP**.

Suivez cette procédure au début d'une séance de TP chaque fois que votre instance EC2 a été arrêtée depuis la séance précédente.

## Symptômes

Après le redémarrage de votre instance EC2, vous pouvez constater que :

- une instance est **Active** dans Horizon mais ne répond pas (SSH, ping) ;
- `apt` ou cloud-init échoue dans une instance (pas d'accès à Internet) ;
- une instance reste bloquée en **powering off** ;
- les volumes ou les objets Swift ne sont plus accessibles.

## Ce qui est perdu, et ce que le script rétablit

| Élément perdu | Conséquence |
|---|---|
| Adresse IP de `br-ex` | IP flottantes injoignables depuis l'EC2 |
| Règle NAT (`MASQUERADE`) | pas d'accès à Internet depuis les instances |
| Périphérique loop de Cinder (LVM) | volumes indisponibles, instances bloquées |
| Montage du disque Swift | objets Swift indisponibles (à partir du Lab 04) |

Le script vérifie d'abord chaque élément et n'agit que si nécessaire : on peut le lancer plusieurs fois sans risque, et il fonctionne pour tous les TP (les étapes qui ne s'appliquent pas, comme Swift avant le Lab 04, sont ignorées).

## 1. Récupérer le script

Sur votre instance EC2 :

```bash
cd ~
wget -O restore_after_reboot.sh https://raw.githubusercontent.com/maymounabensaid/cloud-native-infra-labs/main/common/restore_after_reboot.sh
chmod +x restore_after_reboot.sh     # rendre le script exécutable
```

> `-O` écrase la copie précédente : relancer ces commandes récupère la dernière version du script.

## 2. Rétablir l'environnement

```bash
~/restore_after_reboot.sh
```

## 3. Vérifier les services DevStack (systemd)

Chaque service OpenStack tourne dans une unité systemd dont le nom commence par `devstack@`. Pour les lister toutes :

```bash
sudo systemctl list-units 'devstack@*' --all --no-pager
```

Toutes les unités doivent être `loaded active running`.

**Si une seule unité** est `failed` ou `inactive`, consultez ses journaux, puis redémarrez-la :

```bash
sudo journalctl -u <unite> -n 50 --no-pager
sudo systemctl restart <unite>        # ex. sudo systemctl restart devstack@n-cpu.service
```

**Si plusieurs unités** sont en échec, redémarrez tous les services DevStack d'un coup :

```bash
sudo systemctl restart 'devstack@*'
```

> Le redémarrage complet prend quelques minutes. Attendez la fin, puis relancez `sudo systemctl list-units 'devstack@*' --all --no-pager` pour vérifier.
>
> Les guillemets simples autour de `devstack@*` sont nécessaires : sans eux, le shell pourrait interpréter `*` avant de le transmettre à `systemctl`.

## 4. Vérifier les services depuis OpenStack

```bash
source ~/devstack/openrc admin admin
openstack compute service list
openstack network agent list
```

Tous les services doivent être `up` / `enabled`.

Une unité peut être `active running` dans systemd alors que le service correspondant est encore `down` dans OpenStack (par exemple quand `nova-compute` n'arrive pas à joindre la file de messages). Les deux vérifications sont nécessaires.

> **Remarque :** le nom affiché par `openstack compute service list` (ex. `nova-compute`) n'est pas le nom de l'unité systemd (ex. `devstack@n-cpu.service`). Si un service est `down`, utilisez le tableau ci-dessous pour trouver l'unité à redémarrer.

| Service OpenStack | Unité systemd |
|---|---|
| nova-compute | `devstack@n-cpu.service` |
| nova-scheduler | `devstack@n-sch.service` |
| nova-conductor | `devstack@n-cond-cell1.service`, `devstack@n-super-cond.service` |
| nova-api | `devstack@n-api.service` |
| neutron-server | `devstack@q-svc.service` ou `devstack@neutron-api.service` (selon la version) |
| Keystone | `devstack@keystone.service` |
| Glance | `devstack@g-api.service` |
| Cinder | `devstack@c-api.service`, `devstack@c-vol.service` |

## 5. Repartir d'un environnement propre

Une fois les services rétablis, supprimez les ressources laissées par les TP précédents en suivant [purge-all.md](purge-all.md).