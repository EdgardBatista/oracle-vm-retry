#!/usr/bin/env bash
# Uma rodada: se a VM "securo" ainda nao existe, tenta cria-la (1 OCPU/6 GB, depois 1/4 GB).
# A rede (securo-vcn / securo-subnet) e a chave SSH (ssh/securo.pub) ja foram criadas antes.
set -uo pipefail
C="$OCI_TENANCY_OCID"
out() { echo "$1=$2" >> "$GITHUB_OUTPUT"; }

EXIST=$(oci compute instance list -c "$C" --display-name securo \
  --query 'data[?"lifecycle-state"!=`TERMINATED`] | [0].id' --raw-output 2>/dev/null || true)
if [ -n "$EXIST" ] && [ "$EXIST" != "null" ]; then
  IP=$(oci compute instance list-vnics --instance-id "$EXIST" --query 'data[0]."public-ip"' --raw-output)
  echo "VM ja existe ($IP)."
  out criada sim; out ip "$IP"; out forma "ja existia"
  exit 0
fi

VCN=$(oci network vcn list -c "$C" --display-name securo-vcn --query 'data[0].id' --raw-output)
SUB=$(oci network subnet list -c "$C" --vcn-id "$VCN" --display-name securo-subnet --query 'data[0].id' --raw-output)
IMG=$(oci compute image list -c "$C" --operating-system "Canonical Ubuntu" --operating-system-version "24.04" \
      --shape VM.Standard.A1.Flex --sort-by TIMECREATED --sort-order DESC --query 'data[0].id' --raw-output)
AD=$(oci iam availability-domain list -c "$C" --query 'data[0].name' --raw-output)

for S in "1:6" "1:4"; do
  O=${S%%:*}; M=${S##*:}
  echo "Tentando ${O} OCPU / ${M} GB..."
  if ID=$(oci compute instance launch -c "$C" --availability-domain "$AD" --display-name securo \
        --shape VM.Standard.A1.Flex --shape-config "{\"ocpus\":$O,\"memoryInGBs\":$M}" \
        --image-id "$IMG" --subnet-id "$SUB" --assign-public-ip true --boot-volume-size-in-gbs 50 \
        --ssh-authorized-keys-file ssh/securo.pub \
        --wait-for-state RUNNING --max-wait-seconds 900 --query 'data.id' --raw-output 2> err.txt); then
    IP=$(oci compute instance list-vnics --instance-id "$ID" --query 'data[0]."public-ip"' --raw-output)
    echo "SUCESSO: $IP"
    out criada sim; out ip "$IP"; out forma "${O} OCPU / ${M} GB"
    exit 0
  fi
  grep -o '"message": "[^"]*"' err.txt | head -1 || tail -3 err.txt
  sleep 30
done
echo "Sem vaga nesta rodada."
out criada nao
exit 0
