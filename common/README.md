# Ressources communes

Ressources partagées par tous les TP.

| Fichier | À quoi il sert | Quand l'utiliser |
|---|---|---|
| [ssh-setup.md](ssh-setup.md) | Se connecter à l'instance EC2 avec une seule commande `ssh devstack` | Une fois, sur votre ordinateur, avant le premier TP (à mettre à jour quand le DNS public de l'instance change) |
| [restore-after-reboot.md](restore-after-reboot.md) | Remettre DevStack en état de fonctionnement | Sur l'instance EC2, à chaque fois qu'elle a été arrêtée puis redémarrée |
| [restore_after_reboot.sh](restore_after_reboot.sh) | Script utilisé par `restore-after-reboot.md` | — |
| [purge-all.md](purge-all.md) | Supprimer toutes les ressources laissées par les TP précédents, pour repartir d'un DevStack propre | Sur l'instance EC2, au début de chaque TP, **après** `restore_after_reboot.sh` |
| [purge_all.sh](purge_all.sh) | Script utilisé par `purge-all.md` | — |

## Au début de chaque TP

Sur l'instance EC2, dans cet ordre :

1. `~/restore_after_reboot.sh` — seulement si l'instance a été arrêtée depuis la séance précédente ;
2. `~/purge_all.sh`  --yes — à chaque fois.

