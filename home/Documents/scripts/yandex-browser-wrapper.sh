#!/bin/bash 

if [ "$XDG_SESSION_TYPE" = "wayland" ]; then
  exec /usr/bin/yandex-browser-stable --ozone-platform=wayland --enable-features=UseOzonePlatform "$@"
else 
  exec /usr/bin/yandex-browser-stable "$@"
fi
