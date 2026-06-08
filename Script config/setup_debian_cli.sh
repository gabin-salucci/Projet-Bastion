#!/bin/bash
set -e

GUAC_USER="guacuser"
GUAC_PASS="Guac@User1!"

apt update && apt upgrade -y
apt install -y openssh-server

cp /etc/ssh/sshd_config /etc/ssh/sshd_config.bak

cat >> /etc/ssh/sshd_config <<EOF
PermitRootLogin yes
PasswordAuthentication yes
X11Forwarding no
MaxAuthTries 3
LoginGraceTime 30
EOF

systemctl enable --now ssh
systemctl restart ssh

if ! id "${GUAC_USER}" &>/dev/null; then
  useradd -m -s /bin/bash "${GUAC_USER}"
  echo "${GUAC_USER}:${GUAC_PASS}" | chpasswd
fi

echo "Configuration terminée ! IP : 192.168.139.163 | User : ${GUAC_USER} / ${GUAC_PASS}"
