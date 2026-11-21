# vex-runtime-springboot-azure-starter

Imagen de runtime de vex para la plantilla [`vex-tpl-springboot-azure-starter`](https://github.com/jairoprogramador/vex-tpl-springboot-azure-starter): Spring Boot en Azure Container Apps, **sin secretos** (identidad federada OIDC).

## Contenido

| Pieza | Versión | Cómo se verifica |
|---|---|---|
| Ubuntu 22.04 | fijada por digest | digest en el `FROM` |
| OpenJDK 17 (headless), git, curl | paquetes de Ubuntu | apt |
| Maven | `MAVEN_VERSION` | SHA-512 fijado (`MAVEN_SHA512`) |
| Terraform | `TERRAFORM_VERSION` | SHA-256 fijado por arquitectura |
| Provider `hashicorp/azurerm` | `4.57.0`, espejado en `/opt/tf-providers` | lo instala `terraform providers mirror` en el build |
| Azure CLI | `AZ_CLI_VERSION` (versión exacta de apt, en el `Dockerfile`) | clave de Microsoft con huella fijada (`MS_KEY_FPR`) |
| `vexd` (motor) | `VEX_VERSION` | SHA-256 fijado por arquitectura |
| `vex-azure-login`, `vex-azure-logout` | `VEX_RUNTIME_KIT_VERSION` | SHA-256 fijado de cada uno |

No trae `kubectl` ni `kubelogin`.

Ningún checksum se descarga del mismo servidor que el binario, y ninguna versión viene de fuera del commit (variables del repositorio, `build-args` del workflow): todo está en el `Dockerfile`. El build **falla** si falta algo.

## Acoplamiento con la plantilla

La plantilla declara `azurerm ~> 4.57` y esta imagen espeja `4.57.0`. Si la plantilla sube la restricción, hay que publicar antes una imagen con el provider nuevo (`terraform/providers.tf`). Cualquier otro provider se descarga directo del registro.

## Ejecución con cualquier UID

En Linux la CLI ejecuta el contenedor con el UID/GID del anfitrión. La imagen funciona con un UID arbitrario: `HOME=/home/vex`, `user.home` fijado para Java y Maven, y `/home/vex` y `/home/vex/.m2` escribibles.

La etiqueta `io.vex.cache.m2=/home/vex/.m2` declara dónde vive la caché de Maven (la CLI podrá montar ahí un volumen).

Con Docker *rootless* la CLI usa el UID 0 del contenedor: ahí no hay nada que el paso no pueda escribir.

## Qué puede cambiar un paso para el siguiente

Todos los pasos de un intento corren en el mismo contenedor y con el mismo usuario, y `HOME` es escribible por cualquiera. **La frontera de confianza es el intento, no el paso:** un paso que ejecuta código del proyecto (p. ej. `mvn verify`) puede dejar archivos que lea un paso de nube posterior. La imagen cierra lo que es barato cerrar:

| Qué | Estado |
|---|---|
| Binarios del `PATH`, `/usr/share/maven`, espejo de providers (`/opt/tf-providers`) | De root, solo lectura para el usuario del contenedor |
| Configuración de Terraform | `/etc/vex/terraformrc`, de root. `TF_CLI_CONFIG_FILE` apunta ahí, así que Terraform ignora `~/.terraformrc` y `~/.terraform.d` (sin `dev_overrides` ni espejos plantados) |
| `~/.mavenrc` (lo ejecutaría `mvn`) | Desactivado con `MAVEN_SKIP_RC=1` |
| `safe.directory` de git | No se fija: git conserva su comprobación de dueño. Un paso que use git sobre un directorio de otro dueño debe declararlo él (`git -c safe.directory=<ruta> …`) |

Lo que **no** cierra, porque exige que el paso pueda escribir ahí:

- **El espacio de trabajo** (`/vex/espacio`, el proyecto): incluye `.terraform/`, `.terraform.lock.hcl`, el `plan.out`, el `target/` de Maven y `.git/config`. Un paso de nube ejecuta lo que encuentre.
- **`~/.m2`**: `settings.xml`, extensiones y cualquier plugin o dependencia en caché.
- **El resto de `HOME`**: `~/.gitconfig`, `~/.curlrc`, `~/.config`…
- **`~/.azure`**: sesión, configuración y extensiones de `az` (código Python). Se cierra cuando la CLI apunta `AZURE_CONFIG_DIR` a un directorio efímero por paso (lo respetan `vex-azure-login` y `vex-azure-logout`).
- **Las variables de entorno** las fija la imagen y la CLI para cada comando; un paso no cambia las del siguiente.

Consecuencia práctica: no pongas en la misma plantilla un paso que ejecute código no revisado antes de un paso de nube contando con que «solo el segundo tiene credenciales».

## Construir y probar

```sh
docker build -t starter:test .
VEX_VERSION=<tag del motor sin la v> sh tests/smoke.sh starter:test
```

## Actualizar versiones y checksums

1. `VEX_VERSION=<v> sh scripts/checksums.sh` imprime los `ARG`.
2. Verifica cada valor contra su fuente antes de pegarlo:
   - **Maven:** firma `.asc` del `tar.gz` con las llaves de <https://downloads.apache.org/maven/KEYS>.
   - **Terraform:** `terraform_<v>_SHA256SUMS` y su `.sig` con la llave de HashiCorp (<https://www.hashicorp.com/security>).
   - **vexd:** checksums de su release en GitHub.
   - **vex-azure-login** y **vex-azure-logout:** firma cosign del release (`cosign verify-blob`, ver el README de `vex-runtime-kit`).
3. **Clave de Microsoft:** `gpg --show-keys --with-colons microsoft.asc | awk -F: '$1=="fpr"{print $10}'` y compárala con la huella publicada en la documentación oficial de instalación de Azure CLI en Linux. Va en `MS_KEY_FPR` (hoy `BC52 8686 B50D 79E3 39D3 721C EB3E 94AD BE12 29CF`).
4. **Azure CLI:** elige la versión estable con `apt-cache madison azure-cli` y ponla en el `ARG AZ_CLI_VERSION` del `Dockerfile`. La variable `AZ_CLI_VERSION` del repositorio ya no se usa: bórrala.

## Publicación

Cada push a `main` crea el tag siguiente (`auto-tag.yml`, con `scripts/siguiente-version.sh`). El tag lo empuja `git` con el secreto `WORKFLOW_TRIGGER_TOKEN`, porque un tag empujado con el `GITHUB_TOKEN` no dispara `docker-publish.yml`. Ese secreto debe ser un PAT de permisos finos, limitado a este repositorio y con «Contents: Read and write» como único permiso; ninguna action de terceros lo recibe.

Un tag `vX.Y.Z` construye, pasa la prueba de humo, mide el tamaño y escanea la imagen con Trivy (un CVE crítico con parche detiene la publicación; las excepciones van en `.trivyignore` con fecha y motivo). Tras la aprobación del *environment* `runtime-release`, publica `X.Y.Z` y `sha-…` para `linux/amd64` y `linux/arm64`, firma la imagen por digest con cosign (sin llaves), le adjunta el SBOM (SPDX) y genera la procedencia SLSA. La imagen que se publica se construye sin caché. **No se publica `latest`.**

El resumen del run muestra la referencia `imagen:versión@sha256:…`, que es la que se fija en el *template store*. Para comprobar una imagen publicada:

```sh
cosign verify jairoprogramador/vex-runtime-springboot-azure-starter@sha256:<digest> \
  --certificate-identity-regexp '^https://github\.com/jairoprogramador/vex-runtime-[a-z0-9-]+/\.github/workflows/docker-publish\.yml@refs/tags/v[0-9]+\.[0-9]+\.[0-9]+$' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```
