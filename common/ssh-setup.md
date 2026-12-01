
# Se connecter à l'instance EC2 avec un fichier de configuration SSH

Au lieu de taper à chaque fois la commande complète `ssh -i ... ubuntu@ec2-...`, déclarez votre instance EC2 une seule fois dans un fichier de configuration SSH. Cela corrige aussi l'erreur :

```
Received disconnect from ... : Too many authentication failures
```

Cette erreur se produit quand votre client SSH propose plusieurs clés (celles de `~/.ssh` ou de l'agent SSH) avant la bonne : le serveur ferme la connexion après 6 tentatives échouées. L'option `IdentitiesOnly yes` oblige SSH à utiliser **uniquement** la clé indiquée.

### Trouver les valeurs nécessaires

| Valeur | Où la trouver |
|---|---|
| DNS public de l'instance | Console AWS → EC2 → Instances → votre instance → **Public IPv4 DNS** |
| Utilisateur | `ubuntu` (AMI Ubuntu) |
| Clé privée | le fichier `.pem` téléchargé lors de la création de la paire de clés |

> Le DNS public **change à chaque arrêt et redémarrage de l'instance** (sauf si vous utilisez une Elastic IP). Mettez alors à jour la ligne `HostName`.

### Créer le fichier de configuration

Le fichier s'appelle `config`, **sans extension**, et se trouve dans votre dossier `.ssh` (celui qui contient déjà `known_hosts`).

**Windows (PowerShell)** — remplacez le DNS et le chemin de la clé par les vôtres :

```powershell
@'
Host devstack
    HostName ec2-XX-XX-XX-XX.compute-1.amazonaws.com
    User ubuntu
    IdentityFile C:/Users/<votre-utilisateur>/Documents/awskeys/<votre-cle>.pem
    IdentitiesOnly yes
'@ | Set-Content -Path "$env:USERPROFILE\.ssh\config" -Encoding ascii
```

**Linux / macOS :**

```bash
cat >> ~/.ssh/config <<'EOF'
Host devstack
    HostName ec2-XX-XX-XX-XX.compute-1.amazonaws.com
    User ubuntu
    IdentityFile ~/awskeys/<votre-cle>.pem
    IdentitiesOnly yes
EOF
chmod 600 ~/.ssh/config
chmod 400 ~/awskeys/<votre-cle>.pem
```

> **Pièges sous Windows**
> - Utilisez des **barres obliques** `/` dans `IdentityFile`, et écrivez le chemin complet : `C:/Users/...`. N'utilisez pas `$env:USERNAME` ni `~\...` : SSH ne les comprend pas.
> - Gardez `-Encoding ascii` : avec Windows PowerShell 5, `>` et `Out-File` écrivent en UTF-16, que SSH ne sait pas lire.
> - Si vous créez le fichier avec le Bloc-notes, choisissez **Type : Tous les fichiers**, sinon il est enregistré sous `config.txt` et ignoré.
> - Si votre dossier Documents est synchronisé avec OneDrive, le chemin réel peut être `C:/Users/<votre-utilisateur>/OneDrive/Documents/...`. Vérifiez avec `Test-Path "<chemin de votre .pem>"`, qui doit renvoyer `True`.

### Se connecter

```bash
ssh devstack
```

### Dépannage

| Message | Cause | Solution |
|---|---|---|
| `Too many authentication failures` | plusieurs clés proposées avant la bonne | ajouter `IdentitiesOnly yes` |
| `no such identity: ...` | mauvais chemin dans `IdentityFile` | vérifier le chemin, utiliser `/` et un chemin complet |
| `tilde_expand: No such user` | `~` suivi de `\` | utiliser `/` ou un chemin complet |
| `Permission denied (publickey)` | mauvaise clé pour cette instance, ou mauvais utilisateur | vérifier la paire de clés de l'instance et utiliser `ubuntu` |
| `UNPROTECTED PRIVATE KEY FILE` | fichier `.pem` lisible par d'autres utilisateurs | Linux/macOS : `chmod 400 <cle>.pem` — Windows : `icacls <cle>.pem /inheritance:r /grant:r "$($env:USERNAME):R"` |
| `Connection timed out` | instance arrêtée, DNS modifié, ou port 22 fermé | vérifier l'état de l'instance, le `HostName`, et le groupe de sécurité (SSH depuis votre IP) |