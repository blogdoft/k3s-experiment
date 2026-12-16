FROM data.forgejo.org/forgejo/runner:13.3.0

USER root

RUN apk add --no-cache \
    bash \
    curl \
    git \
    ca-certificates \
    docker-cli \
    containerd \
    nodejs \
    icu-data-full \
    npm \
    kubectl

COPY home-arpa-ca.crt /usr/local/share/ca-certificates/home-arpa-ca.crt
RUN update-ca-certificates

USER root