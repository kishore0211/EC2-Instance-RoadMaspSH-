#!/bin/bash
set -e

echo "Verifying website deployment..."
test -f /var/www/html/index.html
systemctl is-active nginx

echo "Deployment successful!"
