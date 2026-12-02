#!/usr/bin/env bash
# Cria a VM do Securo no Google Cloud (Sao Paulo) e envia o instalador + patch.
set -euo pipefail
P=project-23ef1c28-3e7d-4058-b02
gcloud config set project "$P" >/dev/null
log(){ printf '\n== %s\n' "$*"; }

log "Ativando a API do Compute Engine (1-2 min na primeira vez)..."
gcloud services enable compute.googleapis.com

log "Firewall: liberando 80/443 so para a VM do Securo..."
gcloud compute firewall-rules describe securo-web >/dev/null 2>&1 || \
  gcloud compute firewall-rules create securo-web --network=default \
    --allow=tcp:80,tcp:443 --target-tags=securo-web --source-ranges=0.0.0.0/0 --quiet

ZONE=""
if Z=$(gcloud compute instances list --filter="name=securo" --format="value(zone.basename())" 2>/dev/null) && [ -n "$Z" ]; then
  ZONE="$Z"; log "VM securo ja existe em $ZONE"
else
  for Z in southamerica-east1-b southamerica-east1-a southamerica-east1-c; do
    log "Criando VM em $Z (e2-medium: 2 vCPU, 4 GB)..."
    if gcloud compute instances create securo --zone="$Z" --machine-type=e2-medium \
        --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud \
        --boot-disk-size=40GB --boot-disk-type=pd-balanced \
        --tags=securo-web --quiet; then
      ZONE="$Z"; break
    fi
  done
fi
[ -n "$ZONE" ] || { echo "Nao foi possivel criar a VM."; exit 1; }
echo "$ZONE" > ~/securo-zone

IP=$(gcloud compute instances describe securo --zone="$ZONE" --format="value(networkInterfaces[0].accessConfigs[0].natIP)")
log "Esperando o SSH da VM ($IP)..."
for _ in $(seq 1 30); do
  gcloud compute ssh securo --zone="$ZONE" --quiet --command="true" >/dev/null 2>&1 && break
  sleep 10
done

log "Enviando instalador e patch..."
gcloud compute ssh securo --zone="$ZONE" --quiet --command="mkdir -p ~/securo-custom"
gcloud compute scp --zone="$ZONE" --quiet ~/securo-kit/instalar-servidor.sh securo:~/
gcloud compute scp --zone="$ZONE" --quiet ~/securo-kit/pluggy-workspace.patch securo:~/securo-custom/

log "PRONTO. VM securo em $ZONE, IP $IP"
echo "$IP" > ~/securo-ip
