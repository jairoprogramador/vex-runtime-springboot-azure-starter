#!/bin/sh
# Imprime las líneas ARG de checksums a partir de las fuentes oficiales, para revisarlas y fijarlas
# en el Dockerfile. Es una AYUDA: cada valor se acepta solo después de verificarlo como indica el README
# (firma GPG de Apache y de HashiCorp, release de vex-engine y firma cosign de vex-runtime-kit).
#
# uso: MAVEN_VERSION=… TERRAFORM_VERSION=… VEX_VERSION=… VEX_RUNTIME_KIT_VERSION=… sh scripts/checksums.sh
set -eu

MAVEN_VERSION="${MAVEN_VERSION:-3.9.12}"
TERRAFORM_VERSION="${TERRAFORM_VERSION:-1.13.3}"
VEX_VERSION="${VEX_VERSION:?indica VEX_VERSION (tag del motor, sin la v)}"
VEX_RUNTIME_KIT_VERSION="${VEX_RUNTIME_KIT_VERSION:-1.0.0}"

traer() { curl -fsSL "$1"; }
suma() { # archivo de sumas, nombre del artefacto
  printf '%s\n' "$1" | awk -v f="$2" '$2 == f || $2 == "*" f {print $1}'
}

maven="$(traer "https://archive.apache.org/dist/maven/maven-3/${MAVEN_VERSION}/binaries/apache-maven-${MAVEN_VERSION}-bin.tar.gz.sha512" | awk '{print $1}')"
tf="$(traer "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/terraform_${TERRAFORM_VERSION}_SHA256SUMS")"
vexd="$(traer "https://github.com/jairoprogramador/vex-engine/releases/download/v${VEX_VERSION}/vexd_${VEX_VERSION}_checksums.txt")"
kit() { # nombre del script
  traer "https://github.com/jairoprogramador/vex-runtime-kit/releases/download/v${VEX_RUNTIME_KIT_VERSION}/$1.sha256" | awk '{print $1}'
}

cat <<FIN
ARG MAVEN_VERSION="${MAVEN_VERSION}"
ARG MAVEN_SHA512="${maven}"
ARG TERRAFORM_VERSION="${TERRAFORM_VERSION}"
ARG TERRAFORM_SHA256_amd64="$(suma "$tf" "terraform_${TERRAFORM_VERSION}_linux_amd64.zip")"
ARG TERRAFORM_SHA256_arm64="$(suma "$tf" "terraform_${TERRAFORM_VERSION}_linux_arm64.zip")"
ARG VEX_VERSION="${VEX_VERSION}"
ARG VEXD_SHA256_amd64="$(suma "$vexd" "vexd_linux_amd64.tar.gz")"
ARG VEXD_SHA256_arm64="$(suma "$vexd" "vexd_linux_arm64.tar.gz")"
ARG VEX_RUNTIME_KIT_VERSION="${VEX_RUNTIME_KIT_VERSION}"
ARG VEX_AZURE_LOGIN_SHA256="$(kit vex-azure-login)"
ARG VEX_AZURE_LOGOUT_SHA256="$(kit vex-azure-logout)"
FIN
