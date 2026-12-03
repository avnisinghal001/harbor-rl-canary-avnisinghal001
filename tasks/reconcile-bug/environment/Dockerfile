FROM python:3.12-slim

# Pre-install Terminus-2's terminal tools so agent setup never depends on apt at runtime.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends tmux asciinema \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY reconcile.py /app/reconcile.py
