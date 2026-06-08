#!/bin/bash
set -e

GUAC_VERSION="1.5.4"
GUAC_HOME="/etc/guacamole"
MYSQL_DB="guacamole_db"
MYSQL_USER="guacamole_user"
MYSQL_PASS="Guac@StrongPass1!"

IP_WINDOWS="192.168.139.160"
IP_DEBIAN_CLI="192.168.139.163"
IP_DEBIAN_GUI="192.168.139.166"

apt update && apt upgrade -y

apt install -y build-essential libcairo2-dev libjpeg62-turbo-dev \
  libpng-dev libtool-bin libossp-uuid-dev libavcodec-dev libavformat-dev \
  libavutil-dev libswscale-dev freerdp2-dev libpango1.0-dev libssh2-1-dev \
  libtelnet-dev libvncserver-dev libwebsockets-dev libpulse-dev libssl-dev \
  libvorbis-dev libwebp-dev wget curl tar make gcc default-jdk unzip screen

cd /tmp
wget -q "https://archive.apache.org/dist/guacamole/${GUAC_VERSION}/source/guacamole-server-${GUAC_VERSION}.tar.gz"
tar -xzf "guacamole-server-${GUAC_VERSION}.tar.gz"
cd "guacamole-server-${GUAC_VERSION}"
./configure --with-init-dir=/etc/init.d --disable-guacenc
make -j$(nproc)
make install
ldconfig

cat > /etc/systemd/system/guacd.service <<EOF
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
EOF

systemctl daemon-reload
systemctl enable --now guacd

cd /opt
wget -q "https://archive.apache.org/dist/tomcat/tomcat-9/v9.0.102/bin/apache-tomcat-9.0.102.tar.gz"
tar -xzf apache-tomcat-9.0.102.tar.gz
mv apache-tomcat-9.0.102 tomcat9

cat > /etc/systemd/system/tomcat9.service <<EOF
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
EOF

systemctl daemon-reload
systemctl enable --now tomcat9

cd /tmp
wget -q "https://archive.apache.org/dist/guacamole/${GUAC_VERSION}/binary/guacamole-${GUAC_VERSION}.war"
mv "guacamole-${GUAC_VERSION}.war" /opt/tomcat9/webapps/guacamole.war
mkdir -p ${GUAC_HOME}/{extensions,lib}
echo "GUACAMOLE_HOME=${GUAC_HOME}" >> /opt/tomcat9/bin/setenv.sh
ln -sf ${GUAC_HOME} /opt/tomcat9/.guacamole

apt install -y default-mysql-server

mysql -u root <<SQL
CREATE DATABASE IF NOT EXISTS ${MYSQL_DB} CHARACTER SET utf8 COLLATE utf8_bin;
CREATE USER IF NOT EXISTS '${MYSQL_USER}'@'localhost' IDENTIFIED BY '${MYSQL_PASS}';
GRANT SELECT,INSERT,UPDATE,DELETE ON ${MYSQL_DB}.* TO '${MYSQL_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL

cd /tmp
wget -q "https://archive.apache.org/dist/guacamole/${GUAC_VERSION}/binary/guacamole-auth-jdbc-${GUAC_VERSION}.tar.gz"
tar -xzf "guacamole-auth-jdbc-${GUAC_VERSION}.tar.gz"
cp "guacamole-auth-jdbc-${GUAC_VERSION}/mysql/guacamole-auth-jdbc-mysql-${GUAC_VERSION}.jar" ${GUAC_HOME}/extensions/

wget -q "https://dev.mysql.com/get/Downloads/Connector-J/mysql-connector-j-8.0.33.tar.gz"
tar -xzf mysql-connector-j-8.0.33.tar.gz
cp mysql-connector-j-8.0.33/mysql-connector-j-8.0.33.jar ${GUAC_HOME}/lib/

cat "guacamole-auth-jdbc-${GUAC_VERSION}/mysql/schema/"*.sql | mysql -u root "${MYSQL_DB}"

cat > ${GUAC_HOME}/guacamole.properties <<EOF
guacd-hostname: 127.0.0.1
guacd-port:     4822
mysql-hostname: 127.0.0.1
mysql-port:     3306
mysql-database: ${MYSQL_DB}
mysql-username: ${MYSQL_USER}
mysql-password: ${MYSQL_PASS}
EOF

sed -i 's/port="8080" protocol="HTTP\/1.1"/port="8080" protocol="HTTP\/1.1" address="127.0.0.1"/' /opt/tomcat9/conf/server.xml

apt install -y nginx openssl
mkdir -p /etc/nginx/ssl

openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout /etc/nginx/ssl/guacamole.key \
  -out /etc/nginx/ssl/guacamole.crt \
  -subj "/CN=192.168.139.165" 2>/dev/null

cat > /etc/nginx/sites-available/guacamole <<'NGINX'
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
NGINX

rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/guacamole /etc/nginx/sites-enabled/guacamole
nginx -t

systemctl restart tomcat9 guacd nginx
systemctl enable tomcat9 guacd nginx

echo "Installation terminée ! Accès : https://192.168.139.165"
echo "Login : guacadmin / guacadmin"
