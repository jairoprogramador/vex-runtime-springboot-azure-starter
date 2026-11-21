# Solo declara el provider que la imagen incluye. Debe satisfacer la restricción
# de la plantilla (vex-tpl-springboot-azure-starter usa ~> 4.57).
terraform {
  required_providers {
    azurerm = { source = "hashicorp/azurerm", version = "= 4.57.0" }
  }
}
