#!/bin/zsh
# Checks backing up to git with two folders and a repository on this disk, and what counts as a secret.
# --net   also asks GitHub whether a public repository is public. Nothing about the notes is sent.
set -e
cd ${0:A:h}/..
swiftc -Onone -swift-version 5 app/Store.swift app/Backup.swift app/Secrets.swift tools/backuptest/main.swift -o .build/backuptest -module-name backuptest
.build/backuptest $@
