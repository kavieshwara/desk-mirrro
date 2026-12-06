#!/bin/sh
cd "$(dirname "$0")"
node server.mjs &
SERVER_PID=$!
sleep 1
open http://127.0.0.1:4173
wait "$SERVER_PID"
