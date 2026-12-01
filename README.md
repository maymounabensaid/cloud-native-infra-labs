
# Infrastructures Cloud Natives

Ce dépôt contient les énoncés de TP et les scripts associés du cours **Infrastructures Cloud Natives**. À partir d'un cloud IaaS privé construit avec **OpenStack** (déployé avec DevStack sur une instance AWS EC2), les TP parcourent les quatre volets d'une plateforme cloud native : **infrastructure**, **automatisation**, **orchestration** et **observabilité**.

---

## Les TPs

| TP     | Thème                                                                 | Services / Outils                    | Énoncé          |
| :----- | :-------------------------------------------------------------------- | :----------------------------------- | :-------------- |
| Lab 01 | Déploiement et exploration d'une infrastructure OpenStack             | DevStack, Horizon, CLI               | [lab01](lab01/) |
| Lab 02 | Identité, projets et contrôle d'accès                                 | Keystone                             | [lab02](lab02/) |
| Lab 03 | Calcul et images                                                      | Nova, Glance                         | [lab03](lab03/) |
| Lab 04 | Stockage                                                              | Cinder, Swift                        | [lab04](lab04/) |
| Lab 05 | Réseau : isoler des instances privées derrière un bastion             | Neutron                              | [lab05](lab05/) |
| Lab 06 | Infrastructure as Code                                                | OpenTofu                             | [lab06](lab06/) |
| Lab 07 | Un cluster Kubernetes (k3s) sur OpenStack                             | Nova, Neutron, k3s                   | [lab07](lab07/) |
| Lab 08 | Kubernetes et microservices : déploiement, évolution et observation   | Kubernetes (k3s), kubectl            | [lab08](lab08/) |
| Lab 09 | Du code au déploiement : conteneurs, registre et déploiement continu  | GitHub, registre de conteneurs, k3s  | *à venir*       |
| Lab 10 | OpenStack multi-nœuds et équilibrage de charge                        | DevStack, Octavia, k3s               | *à venir*       |
| Projet | Mini-projet de synthèse : une plateforme cloud native de bout en bout | OpenTofu, k3s, outils de supervision | *à venir*       |

---
## Organisation du dépôt

```text
cloud-native-infra-labs/
├── README.md
├── common/
│   ├── README.md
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
│   ├── README.md
│   └── clean_lab02.sh
├── lab03/
│   ├── README.md
│   └── clean_lab03.sh
├── lab04/
│   ├── README.md
│   ├── clean_lab04.sh
│   └── images/
├── lab05/
│   ├── README.md
│   ├── Command_reference.md
│   └── images/
├── lab06/
│   ├── README.md
│   ├── opentofu-reference.md
│   └── images/
├── lab07/
│   ├── README.md
│   ├── images/
│   └── tofu/
└── lab08/
    ├── README.md
    └── k8s/
        └── guestbook.yaml
```