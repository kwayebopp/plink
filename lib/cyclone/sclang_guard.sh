#!/bin/sh
# Cyclone - live coding patterns in Ruby
# Copyright (C) 2026 Cyclone contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# usage: sclang_guard.sh SCLANG [ARGS...]
#
# Runs sclang and stops its whole process group (sclang and the scsynth it
# boots) when this script's stdin closes. Cyclone holds the other end of
# that pipe, and the OS closes it however Cyclone exits, kill -9 included,
# so SuperCollider never outlives Cyclone. Start this as a process group
# leader.

exec 3<&0 # explicit fd: async lists would otherwise get /dev/null as stdin

"$@" </dev/null &
child=$!

{
  trap '' TERM
  cat <&3 >/dev/null
  kill -TERM 0 2>/dev/null
  sleep 3
  kill -KILL 0 2>/dev/null
} &

wait "$child"
