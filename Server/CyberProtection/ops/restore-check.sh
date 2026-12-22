#!/bin/sh
# Vérifie qu'une sauvegarde se déchiffre et contient le schéma : sh ops/restore-check.sh <fichier.enc>
set -eu
openssl enc -d -aes-256-cbc -pbkdf2 -pass file:/root/.verifie-backup.pass -in "$1" | gunzip | grep -c "CREATE TABLE"
