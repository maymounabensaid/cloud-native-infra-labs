
# Infrastructures Cloud Natives

Ce dépôt contient les énoncés de TP et les scripts associés du cours **Infrastructures Cloud Natives**. À partir d'un cloud IaaS privé construit avec **OpenStack** (déployé avec DevStack sur une instance AWS EC2), les TP parcourent les quatre volets d'une plateforme cloud native : **infrastructure**, **automatisation**, **orchestration** et **observabilité**.

---

## Les TPs

| TP     | Thème                                                               | Services / Outils                   | Énoncé          |
| :----- | :------------------------------------------------------------------ | :---------------------------------- | :-------------- |
| Lab 01 | Déploiement et exploration d'une infrastructure OpenStack           | DevStack, Horizon, CLI              | [lab01](lab01/) |
| Lab 02 | Identité, projets et contrôle d'accès                               | Keystone                            | [lab02](lab02/) |
| Lab 03 | Calcul et images                                                    | Nova, Glance                        | [lab03](lab03/) |
| Lab 04 | Stockage                                                            | Cinder, Swift                       | [lab04](lab04/) |
| Lab 05 | Réseau : isoler des instances privées derrière un bastion           | Neutron                             | [lab05](lab05/) |
| Lab 06 | Infrastructure as Code                                              | OpenTofu                            | [lab06](lab06/) |
| Lab 07 | Un cluster Kubernetes (k3s) sur OpenStack                           | Nova, Neutron, k3s                  | [lab07](lab07/) |
| Lab 08 | Kubernetes et microservices : déploiement, évolution et observation | Kubernetes (k3s), kubectl           | [lab08](lab08/) |
| Lab 09 | Du code au déploiement : conteneurs et registre d'images privé      | Docker, registre privé, Cinder, k3s | [lab09](lab09/) |
| Lab 10 | Exploiter une application : mises à jour, pannes et observabilité   | k3s, Prometheus, Grafana            | [lab10](lab10/) |
| Lab 11 | OpenStack multi-nœuds et équilibrage de charge                      | DevStack, Octavia, k3s              | *à venir*       |

---
## Organisation du dépôt
## Organisation du dépôt

```text
cloud-native-infra-labs/
├── README.md
├── common/
│   ├── README.md
│   ├── aide-memoire.md
│   ├── restore-after-reboot.md
│   ├── restore_after_reboot.sh
│   ├── purge-all.md
│   ├── purge_all.sh
│   └── ssh-setup.md
├── lab01/
│   ├── README.md
│   ├── install-guide.md
│   └── img/
├── lab02/
│   └── README.md
├── lab03/
│   └── README.md
├── lab04/
│   ├── README.md
│   └── images/
├── lab05/
│   ├── README.md
│   └── images/
├── lab06/
│   ├── README.md
│   ├── opentofu-reference.md
│   └── images/
├── lab07/
│   ├── README.md
│   ├── images/
│   └── tofu/
├── lab08/
│   ├── README.md
│   ├── images/
│   └── k8s/
│       └── guestbook.yaml
├── lab09/
│   ├── README.md
│   ├── app/
│   │   ├── app.py
│   │   └── Dockerfile
│   ├── images/
│   └── k8s/
│       └── lab09-app.yaml
└── lab10/
    ├── README.md
    ├── app/
    │   └── app_v2.py
    └── k8s/
        └── monitoring.yaml
```

