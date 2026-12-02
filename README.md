# oracle-vm-retry

Tenta criar uma VM Always Free (Ampere A1, Ubuntu 24.04) chamada `securo` na Oracle Cloud,
região São Paulo, a cada ~10 minutos, até conseguir. Quando consegue, abre uma issue
(o GitHub avisa por e-mail) e desliga o próprio agendamento.

- As credenciais da Oracle ficam em **Settings > Secrets and variables > Actions**, criptografadas;
  nada sensível está neste repositório.
- A chave de API usada aqui serve só para isso e pode ser apagada no console da Oracle
  (Perfil > Chaves de API) quando a VM existir.

Secrets necessários: `OCI_USER_OCID`, `OCI_TENANCY_OCID`, `OCI_FINGERPRINT`, `OCI_PRIVATE_KEY`, `OCI_REGION`, `SSH_PUBLIC_KEY` (chave pública de acesso à VM).
