#!/bin/bash
set -e

VNC_USER="vncuser"
VNC_PASS="Vnc@Pass1!"
VNC_GEOMETRY="1280x720"

apt update && apt upgrade -y
apt install -y xfce4 xfce4-goodies tigervnc-standalone-server \
  tigervnc-common dbus-x11 xfonts-base x11-xserver-utils openssh-server

if ! id "${VNC_USER}" &>/dev/null; then
  useradd -m -s /bin/bash "${VNC_USER}"
  echo "${VNC_USER}:${VNC_PASS}" | chpasswd
fi

su - "${VNC_USER}" -c "
mkdir -p ~/.vnc
printf '${VNC_PASS}\n${VNC_PASS}\nn\n' | vncpasswd
cat > ~/.vnc/xstartup << 'XSTART'
#!/bin/bash
export XKL_XMODMAP_DISABLE=1
export XDG_CURRENT_DESKTOP=XFCE
unset SESSION_MANAGER
unset DBUS_SESSION_BUS_ADDRESS
exec startxfce4
XSTART
chmod +x ~/.vnc/xstartup
"

cat > /etc/systemd/system/vncserver@.service <<EOF
[Unit]
Description=TigerVNC server display %i
After=syslog.target network.target

[Service]
Type=forking
User=${VNC_USER}
PIDFile=/home/${VNC_USER}/.vnc/%H:%i.pid
ExecStartPre=-/usr/bin/vncserver -kill :%i > /dev/null 2>&1
ExecStart=/usr/bin/vncserver :%i -geometry ${VNC_GEOMETRY} -depth 24 -localhost no
ExecStop=/usr/bin/vncserver -kill :%i

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now vncserver@2.service

echo "Configuration terminée ! IP : 192.168.139.166 | Port VNC : 5902 | User : ${VNC_USER} / ${VNC_PASS}"
