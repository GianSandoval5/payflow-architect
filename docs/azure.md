# Laboratorio de PayFlow en Kubernetes y Azure

El chart despliega nueve servicios con acceso interno. El clúster de prueba usa PostgreSQL en un volumen persistente y un único broker Kafka. El almacenamiento de Grafana, Prometheus y Jaeger es efímero. Cada instalación necesita un namespace exclusivo llamado `payflow`. El perfil está pensado para desarrollo y se puede validar sin contratar una suscripción.

## Validar sin crear recursos

**Terminal nueva · raíz del repositorio**. Necesitas Helm 3, Terraform 1.12.2 y, para la validación de esquema opcional, kubeconform. Los scripts empaquetan los archivos de inicialización de la base junto con el chart. Usa el script para incluirlos.

```bash
sh scripts/chart.sh lint
sh scripts/chart.sh template | kubeconform -strict -summary
terraform -chdir=infra/azure init -backend=false
terraform -chdir=infra/azure fmt -check -recursive
terraform -chdir=infra/azure validate
terraform -chdir=infra/azure test
```

El [flujo de integración](../.github/workflows/platform.yml) construye las imágenes con Docker, simula la interrupción de Kafka, prueba telemetría y reutiliza las imágenes en un clúster temporal de kind. La [prueba de infraestructura](../infra/azure/tests/sandbox.tftest.hcl) simula el proveedor AzureRM y verifica el rechazo de un rango de acceso abierto. No se necesita una cuenta de Azure para esos controles.

## Crear una instalación en Azure

Esta sección es opcional. **La aplicación del plan genera recursos facturables**. Revisa primero el alcance y la suscripción. Se necesita Azure CLI, kubelogin, Terraform, kubectl, Helm, Docker con Buildx, Git y permisos para crear los recursos y sus asignaciones de roles. Comprueba la cuota para una VM de cuatro vCPU y la capacidad adicional necesaria para actualizaciones.

El plan crea un grupo de recursos, un registro ACR Basic, un AKS de un nodo, identidades administradas y permisos de extracción, publicación y despliegue. El acceso a la API de Kubernetes se limita al rango indicado. El principal que aplica el plan obtiene administración del clúster y acceso de publicación en el registro. Ninguna aplicación se publica mediante un balanceador externo.

**Terminal · raíz del repositorio.** Tras iniciar sesión, selecciona y verifica la suscripción de laboratorio. Sustituye las variables de ejemplo. El nombre debe ser globalmente único para ACR y el rango debe incluir la IP pública del administrador.

```bash
az login
az account show --query '{name:name,id:id}' --output table
export TF_VAR_subscription_id="$(az account show --query id -o tsv)"
export TF_VAR_name="payflowdemo1234"
export TF_VAR_api_cidr="192.0.2.7/32"
terraform -chdir=infra/azure init
terraform -chdir=infra/azure plan -out=demo.tfplan
```

La dirección 192.0.2.7 es ilustrativa. Reemplázala antes de planificar. Guarda el estado y los planes en un lugar privado. Para un equipo, configura un backend remoto con controles de acceso, bloqueo y versiones antes de aprovisionar.

**Solo después de revisar el plan**, desde la raíz del repositorio, aplica el plan y despliega una revisión limpia. La propagación de permisos de Azure puede tardar unos minutos.

```bash
terraform -chdir=infra/azure apply demo.tfplan
sh scripts/azure.sh
```

El script usa un kubeconfig temporal, publica cuatro imágenes linux/amd64 etiquetadas con el commit, genera un Secret aleatorio en el namespace si aún no existe y ejecuta Helm. El Secret y el volumen deben conservarse juntos para recuperar la base. La entrega de imágenes desde una Mac con Apple Silicon requiere que Docker pueda construir para amd64.

## Acceso de prueba

**Terminal · raíz del repositorio.** Selecciona el clúster de laboratorio para el reenvío de puertos. Comprueba primero que no haya otra instancia local usando el 8080.

```bash
az aks get-credentials --resource-group "$(terraform -chdir=infra/azure output -raw resource_group)" --name "$(terraform -chdir=infra/azure output -raw cluster)" --format exec
kubelogin convert-kubeconfig -l azurecli
kubectl config current-context
kubectl -n payflow get pods
kubectl -n payflow port-forward svc/gateway 8080:8080
```

Abre [la billetera](http://localhost:8080). Para el panel, en otra terminal con el mismo contexto, usa `kubectl -n payflow port-forward svc/risk 8090:8090`. Recupera la clave solo en una terminal privada con `kubectl -n payflow get secret payflow-private -o jsonpath='{.data.RISK_TOKEN}' | openssl base64 -d -A`. El acceso a Grafana sigue el mismo patrón con `svc/grafana`, puerto 3000 y clave `GF_SECURITY_ADMIN_PASSWORD`.

## Cierre del laboratorio

Para retirar la aplicación, revisa el contexto y usa `helm uninstall payflow -n payflow`. Helm conserva el volumen de datos. El clúster, el registro y los discos pueden seguir generando costes. Para retirar el entorno completo, respalda los datos que quieras conservar, revisa `terraform -chdir=infra/azure plan -destroy` y, tras confirmar los recursos, ejecuta `terraform -chdir=infra/azure destroy`. Esta última acción elimina la infraestructura gestionada y puede destruir los datos.
