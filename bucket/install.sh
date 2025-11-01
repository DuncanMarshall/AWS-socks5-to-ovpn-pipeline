#!/bin/bash

set -x
source /etc/environment
LOG_STREAM="socks-to-ovpn-container"

if [ "$IS_PRODUCTION" == "true" ]; then
  echo "Installing for production"
  NUM_SERVICES=4
else
  echo "Installing for test"
  NUM_SERVICES=1
fi


aws logs create-log-group --log-group-name $LOG_GROUP
cat <<EOF > docker-compose.yml
version: '3.9'

services:
EOF

for ((i=1; i<=NUM_SERVICES; i++)); do
cat <<EOF >> docker-compose.yml
  socks-$i:
    image: "kizzx2/openvpn-client-socks"
    logging:
      driver: awslogs
      options:
        awslogs-group: $LOG_GROUP
        awslogs-region: $AWS_REGION
        awslogs-stream: "$LOG_STREAM-$i"
    devices:
      - "/dev/net/tun"
    cap_add:
      - NET_ADMIN
    restart: unless-stopped
    volumes:
      - /ec2-content/vpn/$i/conf.conf:/etc/openvpn/conf.conf:ro
      - /ec2-content/.secrets:/.secrets:ro
      - /ec2-content/up.sh:/etc/openvpn/up.sh
    ports:
      - $((1080+i)):1080
EOF
done

chmod 644 /ec2-content/.secrets
chmod +x /ec2-content/up.sh