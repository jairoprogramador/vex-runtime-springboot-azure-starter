#!/bin/sh
# Prueba de humo de la imagen construida.
# uso: VEX_VERSION=<tag del motor sin la v> sh tests/smoke.sh <imagen>
set -eu

IMG="${1:?uso: VEX_VERSION=<v> sh tests/smoke.sh <imagen>}"
: "${VEX_VERSION:?indica VEX_VERSION}"

run() { docker run --rm --entrypoint sh "$IMG" -c "$1"; }

run 'terraform version'
run 'az version --output tsv >/dev/null'
run 'vex-azure-login --help && vex-azure-logout --help'
run 'java -version 2>&1 | head -1; mvn -v | head -1; curl --version | head -1'
run 'ls /opt/tf-providers/registry.terraform.io/hashicorp/azurerm' | grep -q '4.57.0'

# Esta imagen no trae herramientas de Kubernetes.
if run 'command -v kubectl || command -v kubelogin'; then
  echo "la imagen no debe traer kubectl ni kubelogin" >&2
  exit 1
fi

# No corre como root.
test "$(run 'id -u')" != "0"

# El motor responde y es la versión fijada (vexd no tiene --version: se le pregunta por stdin).
echo '{"jsonrpc":"2.0","id":"1","method":"describir"}' | docker run --rm -i "$IMG" |
  grep -Eq "\"VersionDelMotor\":\"v?${VEX_VERSION}\""

# Con un UID cualquiera (la CLI en Linux usa el del anfitrión): HOME escribible, Maven, git y Java funcionan.
docker run --rm --user 54321:54321 --entrypoint sh "$IMG" -c \
  'cd ~ && touch probe && mvn -v >/dev/null && git --version >/dev/null && java -XshowSettings:properties -version 2>&1 | grep -q "user.home = /home/vex"'

# Lo que un paso de nube ejecuta o lee no lo puede cambiar un paso anterior: ni con el usuario de la
# imagen ni con un UID cualquiera se escribe en PATH, en la configuración de Terraform o en su espejo.
for usuario in vex 54321:54321; do
  docker run --rm --user "$usuario" --entrypoint sh "$IMG" -c '
    for ruta in $(echo "$PATH" | tr ":" " ") /etc/vex /etc/vex/terraformrc /opt/tf-providers "$MAVEN_HOME/conf" /etc/gitconfig; do
      [ ! -w "$ruta" ] || { echo "escribible por el usuario del contenedor: $ruta" >&2; exit 1; }
    done
    test "$TF_CLI_CONFIG_FILE" = /etc/vex/terraformrc'
done

# Archivos plantados en HOME por un paso anterior no se leen ni se ejecutan.
docker run --rm --user 54321:54321 --entrypoint sh "$IMG" -c '
  echo "esto no es HCL {" > ~/.terraformrc && mkdir -p ~/.terraform.d && cp ~/.terraformrc ~/.terraform.d/plantado.tfrc &&
  echo "echo MAVENRC_EJECUTADO; exit 9" > ~/.mavenrc &&
  terraform version >/dev/null && ! mvn -v | grep -q MAVENRC_EJECUTADO'

# Sin safe.directory global: la imagen no desactiva la comprobación de dueño de git.
if run 'git config --system --get-all safe.directory'; then
  echo "la imagen no debe fijar safe.directory" >&2
  exit 1
fi

# La etiqueta de la caché de Maven existe y apunta al directorio esperado.
docker image inspect "$IMG" --format '{{index .Config.Labels "io.vex.cache.m2"}}' | grep -qx /home/vex/.m2

# El espejo de providers funciona sin red.
docker run --rm --network none --entrypoint sh "$IMG" -c \
  'mkdir /tmp/t && cd /tmp/t && printf "terraform {\nrequired_providers {\nazurerm = { source = \"hashicorp/azurerm\", version = \"~> 4.57\" }\n}\n}\n" > m.tf && terraform init -input=false' |
  grep -q 'Terraform has been successfully initialized'

echo "smoke OK"
