# Projet Bastion — Apache Guacamole
**École : La Plateforme** | Centralisation et sécurisation des accès distants

---

## Architecture globale

```
[Navigateur PC]
      │
      │ HTTPS (443)
      ▼
[Bastion 192.168.139.165]
  Nginx (reverse proxy HTTPS)
      │
      │ HTTP (127.0.0.1:8080)
      ▼
  Tomcat 9 + Guacamole WAR
      │
      │ Protocole Guacamole (127.0.0.1:4822)
      ▼
    guacd
      │
      ├── SSH  ──► Debian CLI  192.168.139.163 :22
      ├── VNC  ──► Debian GUI  192.168.139.166 :5902
      └── RDP  ──► Windows 10  192.168.139.160 :3389
```

---

## Inventaire des VMs

| VM | IP | OS | Rôle | Utilisateur |
|---|---|---|---|---|
| Bastion | 192.168.139.165 | Debian 12 CLI | Guacamole + Nginx | gab |
| Debian CLI | 192.168.139.163 | Debian 12 CLI | Cible SSH | guacuser / Guac@User1! |
| Debian GUI | 192.168.139.166 | Debian 12 GUI | Cible VNC | vncuser / Vnc@Pass1! |
| Windows 10 | 192.168.139.160 | Windows 10 | Cible RDP | guacuser / Guac@Win10! |

---

## Job 00 — Recherche et concepts

### RDS (Remote Desktop Services)
Rôle Windows Server permettant d'héberger des sessions bureau à distance
pour plusieurs utilisateurs simultanément. Composants principaux :
- **RD Session Host** : héberge les sessions utilisateurs
- **RD Gateway** : passerelle sécurisée pour les connexions externes
- **RD Licensing** : gestion des licences CAL
- **RD Web Access** : portail web d'accès

### RDP (Remote Desktop Protocol)
Protocole propriétaire Microsoft (port 3389/TCP) pour la prise de contrôle
à distance d'une machine Windows. Transmet le flux graphique chiffré (TLS).

### Apache Guacamole
Passerelle d'accès distant **clientless** (sans logiciel client).
Tout fonctionne dans le navigateur via HTML5.
- **guacamole-client** : webapp Java déployée sur Tomcat
- **guacd** : daemon C qui gère les protocoles RDP/SSH/VNC/Telnet
- Communication entre les deux via le protocole Guacamole sur le port 4822

**Avantages** : aucun client à installer, accès depuis n'importe quel
navigateur, centralisation des connexions, audit et enregistrement possible.

---

## Job 01 — Préparation des VMs

### VM Debian CLI (192.168.139.163)
Installation Debian 12 minimale (sans GUI).
```bash
apt install -y openssh-server
systemctl enable --now ssh
useradd -m -s /bin/bash guacuser
echo "guacuser:Guac@User1!" | chpasswd
```
Configuration SSH (`/etc/ssh/sshd_config`) :
```
PermitRootLogin yes
PasswordAuthentication yes
MaxAuthTries 3
```

### VM Debian GUI (192.168.139.166)
Installation Debian 12 avec interface graphique XFCE4 + TigerVNC.
```bash
apt install -y xfce4 xfce4-goodies tigervnc-standalone-server tigervnc-common dbus-x11
useradd -m -s /bin/bash vncuser
echo "vncuser:Vnc@Pass1!" | chpasswd
```
Configuration du xstartup (`/home/vncuser/.vnc/xstartup`) :
```bash
#!/bin/bash
export XKL_XMODMAP_DISABLE=1
export XDG_CURRENT_DESKTOP=XFCE
unset SESSION_MANAGER
unset DBUS_SESSION_BUS_ADDRESS
exec startxfce4
```
Service systemd (`/etc/systemd/system/vncserver@.service`) :
```ini
[Unit]
Description=TigerVNC server display %i
After=syslog.target network.target

[Service]
Type=forking
User=vncuser
ExecStartPre=-/usr/bin/vncserver -kill :%i > /dev/null 2>&1
ExecStart=/usr/bin/vncserver :%i -geometry 1280x720 -depth 24 -localhost no
ExecStop=/usr/bin/vncserver -kill :%i

[Install]
WantedBy=multi-user.target
```
VNC démarré sur le display **:2** (port **5902**) :
```bash
systemctl enable --now vncserver@2.service
```

### VM Windows 10 (192.168.139.160)
Activation RDP et création utilisateur via PowerShell (admin) :
```powershell
# Activer RDP
Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server' `
    -Name "fDenyTSConnections" -Value 0

# Pare-feu
netsh advfirewall firewall set rule group="bureau à distance" new enable=Yes

# Utilisateur
New-LocalUser -Name "guacuser" -Password (ConvertTo-SecureString "Guac@Win10!" -AsPlainText -Force)
Add-LocalGroupMember -Group "Utilisateurs du Bureau à distance" -Member "guacuser"
```

---

## Job 02 — Installation du Bastion

### 1. Compilation de guacd
```bash
apt install -y build-essential libcairo2-dev libjpeg62-turbo-dev libpng-dev \
  libtool-bin libossp-uuid-dev libavcodec-dev libavformat-dev libavutil-dev \
  libswscale-dev freerdp2-dev libpango1.0-dev libssh2-1-dev libtelnet-dev \
  libvncserver-dev libwebsockets-dev libpulse-dev libssl-dev libvorbis-dev libwebp-dev

cd /tmp
wget https://archive.apache.org/dist/guacamole/1.5.4/source/guacamole-server-1.5.4.tar.gz
tar -xzf guacamole-server-1.5.4.tar.gz
cd guacamole-server-1.5.4
./configure --with-init-dir=/etc/init.d --disable-guacenc
make -j$(nproc) && make install
ldconfig
```
> **Note** : `--disable-guacenc` est nécessaire sur Debian 12 à cause d'une
> incompatibilité avec les versions récentes de FFmpeg.

Démarrage de guacd :
```bash
/usr/local/sbin/guacd -b 127.0.0.1 -p /var/run/guacd.pid
```
Service systemd (`/etc/systemd/system/guacd.service`) :
```ini
[Unit]
Description=Guacamole proxy daemon
After=network.target

[Service]
Type=forking
ExecStart=/usr/local/sbin/guacd -b 127.0.0.1 -p /var/run/guacd.pid
PIDFile=/var/run/guacd.pid
Restart=always

[Install]
WantedBy=multi-user.target
```

### 2. Installation Tomcat 9
> **Note** : `tomcat9` n'est plus disponible dans les dépôts Debian 12.
> Installation manuelle depuis les sources Apache.

```bash
apt install -y default-jdk
cd /opt
wget https://archive.apache.org/dist/tomcat/tomcat-9/v9.0.102/bin/apache-tomcat-9.0.102.tar.gz
tar -xzf apache-tomcat-9.0.102.tar.gz
mv apache-tomcat-9.0.102 tomcat9
```
Service systemd (`/etc/systemd/system/tomcat9.service`) :
```ini
[Unit]
Description=Apache Tomcat 9
After=network.target

[Service]
Type=forking
Environment=JAVA_HOME=/usr/lib/jvm/default-java
Environment=CATALINA_HOME=/opt/tomcat9
Environment=GUACAMOLE_HOME=/etc/guacamole
ExecStart=/opt/tomcat9/bin/startup.sh
ExecStop=/opt/tomcat9/bin/shutdown.sh
Restart=on-failure

[Install]
WantedBy=multi-user.target
```

### 3. Déploiement du WAR Guacamole
```bash
wget https://archive.apache.org/dist/guacamole/1.5.4/binary/guacamole-1.5.4.war
cp guacamole-1.5.4.war /opt/tomcat9/webapps/guacamole.war
mkdir -p /etc/guacamole/{extensions,lib}
echo "GUACAMOLE_HOME=/etc/guacamole" >> /opt/tomcat9/bin/setenv.sh
ln -sf /etc/guacamole /opt/tomcat9/.guacamole
```

### 4. MySQL + Extension JDBC
```bash
apt install -y default-mysql-server

mysql -u root <<SQL
CREATE DATABASE guacamole_db CHARACTER SET utf8 COLLATE utf8_bin;
CREATE USER 'guacamole_user'@'localhost' IDENTIFIED BY 'Guac@StrongPass1!';
GRANT SELECT,INSERT,UPDATE,DELETE ON guacamole_db.* TO 'guacamole_user'@'localhost';
FLUSH PRIVILEGES;
SQL

# Extension JDBC
wget https://archive.apache.org/dist/guacamole/1.5.4/binary/guacamole-auth-jdbc-1.5.4.tar.gz
tar -xzf guacamole-auth-jdbc-1.5.4.tar.gz
cp guacamole-auth-jdbc-1.5.4/mysql/guacamole-auth-jdbc-mysql-1.5.4.jar /etc/guacamole/extensions/

# Connecteur MySQL Java
wget https://dev.mysql.com/get/Downloads/Connector-J/mysql-connector-j-8.0.33.tar.gz
tar -xzf mysql-connector-j-8.0.33.tar.gz
cp mysql-connector-j-8.0.33/mysql-connector-j-8.0.33.jar /etc/guacamole/lib/

# Initialisation du schéma
cat guacamole-auth-jdbc-1.5.4/mysql/schema/*.sql | mysql -u root guacamole_db
```

### 5. Configuration Guacamole
Fichier `/etc/guacamole/guacamole.properties` :
```properties
guacd-hostname: 127.0.0.1
guacd-port:     4822
mysql-hostname: 127.0.0.1
mysql-port:     3306
mysql-database: guacamole_db
mysql-username: guacamole_user
mysql-password: Guac@StrongPass1!
```

### 6. Connexions configurées dans Guacamole
| Nom | Protocole | Hostname | Port | Identifiant | Mot de passe |
|---|---|---|---|---|---|
| Debian-SSH | SSH | 192.168.139.163 | 22 | guacuser | Guac@User1! |
| Debian-VNC | VNC | 192.168.139.166 | 5902 | — | Vnc@Pass1! |
| Windows-RDP | RDP | 192.168.139.160 | 3389 | guacuser | Guac@Win10! |

Accès Guacamole :
- URL : `https://192.168.139.165`
- Login admin : `guacadmin` / `guacadmin`

---

## Job 03 — Sécurisation HTTPS avec Nginx

### Restriction de Tomcat à localhost
Dans `/opt/tomcat9/conf/server.xml`, le connecteur HTTP est restreint :
```xml
<Connector port="8080" protocol="HTTP/1.1" address="127.0.0.1" ... />
```
Tomcat n'est plus accessible depuis l'extérieur, uniquement via Nginx.

### Certificat SSL auto-signé
```bash
openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout /etc/nginx/ssl/guacamole.key \
  -out /etc/nginx/ssl/guacamole.crt \
  -subj "/CN=192.168.139.165"
```

### Configuration Nginx (`/etc/nginx/sites-available/guacamole`)
```nginx
server {
    listen 80 default_server;
    return 301 https://$host$request_uri;
}
server {
    listen 443 ssl default_server;
    ssl_certificate     /etc/nginx/ssl/guacamole.crt;
    ssl_certificate_key /etc/nginx/ssl/guacamole.key;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_ciphers         HIGH:!aNULL:!MD5;

    location / {
        proxy_pass http://127.0.0.1:8080/guacamole/;
        proxy_buffering off;
        proxy_http_version 1.1;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection $http_connection;
        proxy_cookie_path /guacamole/ /;
        access_log off;
    }
}
```
Le HTTP (port 80) redirige automatiquement vers HTTPS (port 443).

---

## Job 04 — Groupes et utilisateurs

### Groupes créés dans Guacamole
| Groupe | Accès |
|---|---|
| Admin | Toutes les connexions + administration |
| Windaube | Windows-RDP uniquement |
| Linux | Debian-SSH + Debian-VNC |
| UI | Windows-RDP + Debian-VNC |

### Procédure de création
Dans **⚙️ Paramètres → Groupes → Nouveau groupe** :
1. Créer le groupe avec son nom
2. Dans l'onglet **Connexions** du groupe, cocher les connexions autorisées
3. Pour le groupe Admin, cocher aussi **Administrateur système**

### Utilisateurs exemples
| Utilisateur | Groupe | Accès |
|---|---|---|
| alice | Admin | Tout |
| bob | Windaube | Windows uniquement |
| carol | Linux | SSH + VNC |
| dave | UI | Windows + VNC GUI |

Création dans **⚙️ Paramètres → Utilisateurs → Nouvel utilisateur** :
définir login/mot de passe puis affecter le groupe dans l'onglet **Groupes**.

---

## Job 05 — Double interface réseau

### Objectif
Isoler le trafic utilisateurs du trafic vers les VMs cibles :
- **Interface 1 (ens33)** : réseau utilisateurs → portail Guacamole
- **Interface 2** : réseau interne → VMs cibles uniquement

### Configuration VMware
Sur la VM Bastion (éteinte) :
- Carte réseau 1 : NAT ou Bridged (réseau utilisateurs)
- Carte réseau 2 : Host-only ou LAN Segment (réseau interne isolé)

### Configuration réseau Debian (`/etc/network/interfaces`)
```
# Interface 1 - portail (existante)
auto ens33
iface ens33 inet dhcp

# Interface 2 - réseau interne VMs
auto ens34
iface ens34 inet static
  address 192.168.50.1
  netmask 255.255.255.0
```

### Nouvelles IPs des VMs cibles (réseau interne)
| VM | Nouvelle IP |
|---|---|
| Debian CLI | 192.168.50.20 |
| Debian GUI | 192.168.50.30 |
| Windows 10 | 192.168.50.10 |

Les connexions Guacamole sont mises à jour avec ces nouvelles IPs.

---

## Bonus — Double authentification (MFA/TOTP)

### Installation de l'extension TOTP
```bash
wget https://archive.apache.org/dist/guacamole/1.5.4/binary/guacamole-auth-totp-1.5.4.tar.gz
tar -xzf guacamole-auth-totp-1.5.4.tar.gz
cp guacamole-auth-totp-1.5.4/guacamole-auth-totp-1.5.4.jar /etc/guacamole/extensions/
```

### Configuration dans `guacamole.properties`
```properties
totp-issuer: Bastion
totp-digits: 6
totp-period: 30
totp-mode: sha1
```

```bash
systemctl restart tomcat9
```

### Utilisation
Au prochain login, chaque utilisateur voit un QR code à scanner avec
une application TOTP (Google Authenticator, Aegis, Authy).
Un code à 6 chiffres est ensuite requis à chaque connexion.

---

## Commandes de maintenance

### Vérifier tous les services
```bash
ss -tlnp | grep 4822       # guacd (doit être sur 127.0.0.1)
ss -tlnp | grep 8080       # tomcat (doit être sur 127.0.0.1)
systemctl status nginx
systemctl status tomcat9
```

### Redémarrer tous les services
```bash
/usr/local/sbin/guacd -b 127.0.0.1 -p /var/run/guacd.pid
systemctl restart tomcat9
systemctl restart nginx
```

### Logs
```bash
tail -f /opt/tomcat9/logs/catalina.out   # Logs Tomcat/Guacamole
journalctl -u nginx -f                   # Logs Nginx
```

### Vérifier la connectivité vers les VMs
```bash
nc -zv 192.168.139.163 22    # SSH Debian CLI
nc -zv 192.168.139.166 5902  # VNC Debian GUI
nc -zv 192.168.139.160 3389  # RDP Windows
```

---

## Structure des fichiers importants

```
/etc/guacamole/
├── guacamole.properties          # Config principale (guacd + MySQL)
├── extensions/
│   ├── guacamole-auth-jdbc-mysql-1.5.4.jar
│   └── guacamole-auth-totp-1.5.4.jar    # (Bonus MFA)
└── lib/
    └── mysql-connector-j-8.0.33.jar

/opt/tomcat9/
├── webapps/
│   └── guacamole.war             # Application Guacamole
├── bin/setenv.sh                 # GUACAMOLE_HOME défini ici
└── logs/catalina.out             # Logs principaux

/etc/nginx/
├── sites-available/guacamole     # Config reverse proxy
└── ssl/
    ├── guacamole.crt             # Certificat auto-signé
    └── guacamole.key             # Clé privée

/etc/systemd/system/
├── tomcat9.service               # Service Tomcat 9
└── guacd.service                 # Service guacd
```

---

## Récapitulatif des Jobs

| Job | Description | État |
|---|---|---|
| Job 00 | Recherche RDS, RDP, Guacamole | ✅ Fait |
| Job 01 | Préparation des 4 VMs | ✅ Fait |
| Job 02 | Installation Bastion + connexions | ✅ Fait |
| Job 03 | Reverse proxy HTTPS Nginx | ✅ Fait |
| Job 04 | Groupes et utilisateurs | ✅ Fait |
| Job 05 | Double interface réseau | ✅ Fait |
| Bonus | MFA TOTP | ✅ Fait |
