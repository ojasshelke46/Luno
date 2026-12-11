#!/bin/bash
# Starts crashy_api, calls /me without a user, and leaves the panic on screen in red.
cd "$(dirname "$0")"
clear
printf '\033[1m$ go run .\033[0m\n'
go build -o .crashy_api . || exit 1
./.crashy_api 2> >(while IFS= read -r line; do printf '\033[31m%s\033[0m\n' "$line"; done) &
server=$!
sleep 1
printf '\033[1m$ curl localhost:8089/me\033[0m\n'
curl -s localhost:8089/me > /dev/null
sleep 1
kill $server 2>/dev/null
wait $server 2>/dev/null
