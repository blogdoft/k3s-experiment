#!/bin/bash
# Gera o ConfigMap do tema de login "blogdoft" (glassmorphism) a partir de login/.
# As chaves (theme.properties, glass.css, template.ftl) sao as mesmas que o StatefulSet do Keycloak
# monta em /opt/keycloak/themes/blogdoft/login (glass.css -> resources/css/glass-v1.css),
# entao nao ha mudanca no StatefulSet. Copie o resultado para k3s-apps:
#   artifacts/security/keycloak/manifests/ (o ArgoCD reverte alteracoes feitas direto no cluster).
set -euo pipefail
cd "$(dirname "$0")"

kubectl create configmap keycloak-blogdoft-login-theme --namespace keycloak \
  --from-file=theme.properties=login/theme.properties \
  --from-file=glass.css=login/glass.css \
  --from-file=template.ftl=login/template.ftl \
  --dry-run=client -o yaml \
| kubectl label --local -f - -o yaml app=keycloak app.kubernetes.io/component=theme app.kubernetes.io/name=keycloak \
> keycloak-blogdoft-login-theme.yaml

echo "Gerado: $(pwd)/keycloak-blogdoft-login-theme.yaml"
