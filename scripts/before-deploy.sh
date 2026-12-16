#!/bin/bash
set -e

echo "Preparing website deployment..."
mkdir -p /var/www/html
nginx -t
