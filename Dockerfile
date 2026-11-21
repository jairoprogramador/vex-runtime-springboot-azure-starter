# ============================================================
# Stage 1: descarga y verificación de binarios
# Cada descarga se compara con un checksum o una huella FIJADOS aquí (scripts/checksums.sh
# ayuda a obtenerlos; se aceptan solo tras verificarlos contra la fuente oficial, ver README).
# ============================================================
FROM ubuntu:22.04@sha256:f9ff1df8e3e896d1c031de656e6b21ef91329419aba21e4a2029f0543e97243b AS downloader

ARG MAVEN_VERSION="3.9.12"
ARG MAVEN_SHA512="0a1be79f02466533fc1a80abbef8796e4f737c46c6574ede5658b110899942a94db634477dfd3745501c80aef9aac0d4f841d38574373f7e2d24cce89d694f70"
ARG TERRAFORM_VERSION="1.13.3"
ARG TERRAFORM_SHA256_amd64="71fc43d92ea09907be5d416d2405a6a9c2d1ceaed633f5e175c0af26e8c4b365"
ARG TERRAFORM_SHA256_arm64="fa82fb1b08354573467557f33e6a15e7f9e1bba74eb15492f151ca27525d2acc"
# Pendientes de fijar (el build falla mientras estén vacíos): dependen de publicar el tag del
# motor con show/redacción de JWT/contexto y el release del kit.
ARG VEX_VERSION=""
ARG VEXD_SHA256_amd64=""
ARG VEXD_SHA256_arm64=""
ARG VEX_RUNTIME_KIT_VERSION="1.0.0"
ARG VEX_AZURE_LOGIN_SHA256=""
ARG VEX_AZURE_LOGOUT_SHA256=""
# Huella de la clave «Microsoft (Release signing)» con la que se firma el repositorio apt de Azure CLI.
ARG MS_KEY_FPR="BC528686B50D79E339D3721CEB3E94ADBE1229CF"
ARG TARGETARCH

RUN apt-get update && \
    apt-get install -y --no-install-recommends curl unzip ca-certificates gnupg && \
    rm -rf /var/lib/apt/lists/*

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

RUN for v in VEX_VERSION VEXD_SHA256_${TARGETARCH} VEX_AZURE_LOGIN_SHA256 VEX_AZURE_LOGOUT_SHA256 MS_KEY_FPR; do \
      [ -n "${!v}" ] || { echo "falta el ARG $v (ver README: fijar checksums)"; exit 1; }; \
    done && mkdir -p /opt/bin

RUN curl -fsSL "https://archive.apache.org/dist/maven/maven-3/${MAVEN_VERSION}/binaries/apache-maven-${MAVEN_VERSION}-bin.tar.gz" -o /tmp/maven.tar.gz && \
    echo "${MAVEN_SHA512}  /tmp/maven.tar.gz" | sha512sum --check && \
    mkdir -p /opt/maven && \
    tar -xzf /tmp/maven.tar.gz -C /opt/maven --strip-components=1

RUN esperado="TERRAFORM_SHA256_${TARGETARCH}" && \
    curl -fsSL "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/terraform_${TERRAFORM_VERSION}_linux_${TARGETARCH}.zip" -o /tmp/terraform.zip && \
    echo "${!esperado}  /tmp/terraform.zip" | sha256sum --check && \
    unzip /tmp/terraform.zip terraform -d /opt/bin/

RUN esperado="VEXD_SHA256_${TARGETARCH}" && \
    curl -fsSL "https://github.com/jairoprogramador/vex-engine/releases/download/v${VEX_VERSION}/vexd_linux_${TARGETARCH}.tar.gz" -o /tmp/vexd.tar.gz && \
    echo "${!esperado}  /tmp/vexd.tar.gz" | sha256sum --check && \
    mkdir -p /tmp/vexd && \
    tar -xzf /tmp/vexd.tar.gz -C /tmp/vexd && \
    mv /tmp/vexd/vexd /opt/bin/ && \
    chmod 755 /opt/bin/vexd

RUN for par in "vex-azure-login:${VEX_AZURE_LOGIN_SHA256}" "vex-azure-logout:${VEX_AZURE_LOGOUT_SHA256}"; do \
      script="${par%%:*}" && \
      curl -fsSL -o "/opt/bin/$script" "https://github.com/jairoprogramador/vex-runtime-kit/releases/download/v${VEX_RUNTIME_KIT_VERSION}/$script" && \
      echo "${par#*:}  /opt/bin/$script" | sha256sum --check && \
      chmod 755 "/opt/bin/$script" || exit 1; \
    done

# La clave de Microsoft se usa solo si su huella es la fijada.
RUN curl -fsSL https://packages.microsoft.com/keys/microsoft.asc -o /tmp/microsoft.asc && \
    test "$(gpg --show-keys --with-colons /tmp/microsoft.asc | awk -F: '$1=="fpr"{print $10; exit}')" = "${MS_KEY_FPR}" && \
    gpg --dearmor -o /opt/microsoft.gpg /tmp/microsoft.asc

# Providers de Terraform espejados: los pasos no descargan cientos de MB en cada contenedor.
COPY terraform/providers.tf /tmp/tfmirror/providers.tf
RUN cd /tmp/tfmirror && /opt/bin/terraform providers mirror -platform="linux_${TARGETARCH}" /opt/tf-providers

# ============================================================
# Stage 2: imagen final de runtime
# ============================================================
FROM ubuntu:22.04@sha256:f9ff1df8e3e896d1c031de656e6b21ef91329419aba21e4a2029f0543e97243b

ARG DEV_GID=1001
ARG DEV_UID=1001
ARG TARGETARCH
ARG VEX_VERSION
ARG VEX_RUNTIME_KIT_VERSION
# Versión exacta del paquete apt. Vive aquí, en el commit, para que el tag determine la imagen.
ARG AZ_CLI_VERSION="2.93.0-1~jammy"

ENV DEBIAN_FRONTEND=noninteractive

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

RUN groupadd -o --system --gid "$DEV_GID" vex && \
    useradd --system --uid "$DEV_UID" --gid vex --shell /bin/bash --create-home vex

RUN apt-get update && \
    apt-get install -y --no-install-recommends ca-certificates && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

COPY --from=downloader /opt/microsoft.gpg /etc/apt/keyrings/microsoft.gpg
RUN echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/microsoft.gpg] https://packages.microsoft.com/repos/azure-cli/ jammy main" \
    > /etc/apt/sources.list.d/azure-cli.list

RUN test -n "${AZ_CLI_VERSION}" || { echo "falta el ARG AZ_CLI_VERSION (ver README: fijar checksums)"; exit 1; } && \
    apt-get update && \
    apt-get install -y --no-install-recommends git curl openjdk-17-jdk-headless "azure-cli=${AZ_CLI_VERSION}" && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

COPY --from=downloader /opt/maven /usr/share/maven
COPY --from=downloader /opt/bin/terraform /opt/bin/vexd /opt/bin/vex-azure-login /opt/bin/vex-azure-logout /usr/local/bin/
COPY --from=downloader /opt/tf-providers /opt/tf-providers
# Fuera de HOME y de root: HOME es escribible por cualquier paso, y quien cambia este archivo
# (dev_overrides, otro espejo) decide qué binario ejecuta Terraform en el paso de nube.
COPY terraform/terraformrc /etc/vex/terraformrc

ENV JAVA_HOME=/usr/lib/jvm/java-17-openjdk-${TARGETARCH}
ENV MAVEN_HOME=/usr/share/maven
ENV PATH="$JAVA_HOME/bin:$MAVEN_HOME/bin:$PATH"

ENV VEX_ALMACEN=/vex/almacen
ENV VEX_ESPACIO=/vex/espacio
ENV VEX_MATERIAL=/vex/material

# En Linux la CLI ejecuta el contenedor con el UID del anfitrión: HOME y la caché de Maven
# deben servir a un UID cualquiera, sin entrada en /etc/passwd. Por eso son 0777, y por eso
# nada de lo que un paso de nube ejecuta puede depender de un archivo de HOME (ver README).
ENV HOME=/home/vex
ENV MAVEN_OPTS="-Duser.home=/home/vex -XX:MaxRAMPercentage=50 -XX:+ExitOnOutOfMemoryError"
ENV JAVA_TOOL_OPTIONS="-Duser.home=/home/vex -XX:MaxRAMPercentage=50 -XX:+ExitOnOutOfMemoryError"
# Con esta variable Terraform ignora ~/.terraformrc y ~/.terraform.d.
ENV TF_CLI_CONFIG_FILE=/etc/vex/terraformrc
# mvn no ejecuta ~/.mavenrc.
ENV MAVEN_SKIP_RC=1

RUN mkdir -p "$VEX_ALMACEN" "$VEX_ESPACIO" "$VEX_MATERIAL" /home/vex/.m2 /home/vex/app && \
    chown -R vex:vex /vex /home/vex && \
    chmod 0777 /home/vex /home/vex/.m2 /home/vex/app

LABEL org.opencontainers.image.source="https://github.com/jairoprogramador/vex-runtime-springboot-azure-starter" \
      org.opencontainers.image.title="vex-runtime-springboot-azure-starter" \
      org.opencontainers.image.description="Runtime de vex para Spring Boot en Azure Container Apps, sin secretos" \
      io.vex.runtime.vexd="${VEX_VERSION}" \
      io.vex.runtime.kit="${VEX_RUNTIME_KIT_VERSION}" \
      io.vex.cache.m2="/home/vex/.m2"

USER vex

WORKDIR /home/vex/app

ENTRYPOINT [ "vexd" ]
