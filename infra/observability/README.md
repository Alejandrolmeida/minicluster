# Observabilidad local del MiniCluster

## Arquitectura

- OpenObserve se ejecuta en `rpi-05` (`192.168.50.1`) en modo local, con datos persistentes en el SSD del nodo.
- El puerto `5080` escucha solo en la interfaz de la LAN del clúster.
- Fluent Bit se instala como servicio nativo en los nodos: `rpi-02`, `rpi-03` y `jetson-01/02/03`. No se instala en el gateway durante esta fase para reducir su carga; puede añadirse después de medir el servicio central.
- Cada agente envía el journal y los logs JSON de Docker a `cluster_logs`; las muestras de CPU y RAM se envían cada 30 segundos a `cluster_metrics`.

## Límites y almacenamiento

Compose declara `mem_limit: 1g`, `cpus: 1.0` y `pids_limit: 256`. Docker aplica el tope de memoria solo si el kernel expone el controlador `memory` de cgroups; comprobar el valor efectivo con `docker inspect` antes de dejar el servicio activo. Esto limita el contenedor cuando está soportado, pero no constituye una garantía absoluta de que el host nunca tenga presión de memoria/CPU: el kernel y los demás servicios comparten el equipo.

Se desactivan las cachés de memoria y disco, se limita cada memtable a 64 MB y el total a 128 MB, se reduce la cola en memoria a 32 MB y se desactiva el modo rápido de compactación. La retención de 30 días es una política de borrado, no una cuota dura del volumen: el consumo real depende del caudal de logs y del ciclo de compactación. Mantener el directorio `data` en el SSD evita escribir en la microSD; vigilar el espacio disponible.

## Preparar el servidor en rpi-05

Desde la carpeta `infra/observability/openobserve` del repositorio:

1. Crear la configuración local: `cp .env.example .env`.
2. Editar `.env` y sustituir la contraseña de ejemplo por una contraseña larga y aleatoria. No copiar `.env` al repositorio ni compartir la contraseña de administrador con los agentes.
3. Crear `data` en un volumen del SSD del Pi 5, o confirmar que la carpeta del repositorio ya reside en dicho volumen.
4. Comprobar la configuración con `docker compose config -q`. Antes de arrancar, confirmar que Docker puede aplicar memoria: tras crear el contenedor, `docker inspect --format '{{.HostConfig.Memory}}' openobserve` debe mostrar un valor mayor que cero. Si Docker avisa de que descarta el límite o devuelve cero, detener el contenedor y no continuar hasta habilitar el controlador de memoria de cgroups y reiniciar el host en una ventana de mantenimiento.
5. Arrancar con `docker compose up -d` solo tras verificar el límite efectivo.
6. Consultar `docker stats openobserve` y `docker compose logs --tail=100 openobserve`. UI e ingesta: `http://192.168.50.1:5080`.
7. Crear en OpenObserve una cuenta de ingesta separada y con permisos mínimos. La contraseña debe ser distinta de la cuenta raíz.

El `latest` mantiene la propuesta original, pero puede cambiar entre despliegues. Antes de actualizar, respaldar `data` y anotar la versión desplegada; para producción estable, fijar un tag probado.

## Instalar Fluent Bit en los nodos

La URL `https://githubusercontent.com` del borrador no es un instalador. La guía oficial publica paquetes por distribución y arquitectura y un script de ayuda en `https://raw.githubusercontent.com/fluent/fluent-bit/master/install.sh`; ese script debe revisarse antes de ejecutarlo. La guía oficial también advierte que sistemas antiguos pueden requerir paquetes propios o compilación.

Inventario validado por SSH: `rpi-02` usa Raspberry Pi OS/Raspbian 12, ARMv7, microSD de 15 GB; `rpi-03` usa Raspbian 13, ARMv7, almacenamiento de 116 GB; las tres Jetson usan Ubuntu 18.04 ARM64, GLIBC 2.27. Fluent Bit 4 dejó de publicar paquetes oficiales para Ubuntu 18.04; no se instalará esa versión en las Jetson. Pi 2/3 tampoco coinciden con las versiones de Raspbian 10/11 citadas en la matriz oficial, por lo que su paquete ARMv7 debe validarse antes de instalar. Además, Jetson 01 está ejecutando el MCP jurídico y Jetson 02/03 los workers Codex; revisar y excluir datos sensibles de sus logs Docker antes de recogerlos.

## Estado del primer arranque

El primer arranque detectó `memory` deshabilitado y Docker descartó el límite; OpenObserve se detuvo. Con autorización, se respaldó `/boot/firmware/cmdline.txt`, se habilitó el controlador de memoria y se reinició rpi-05. Ahora `docker inspect` confirma `HostConfig.Memory=1073741824` (1 GiB), `/healthz` responde HTTP 200 y el gateway/DHCP/DNS continúa activo. La primera muestra fue de unos 353 MiB y 0,14% CPU, sin reinicios; se mantiene observación de estabilidad. La contraseña está en `/home/alejandrolmeida/openobserve/.env` con permisos `0600`. Aún no hay agentes enviando datos.

En cada nodo compatible:

1. Instalar desde el repositorio oficial apropiado a su distribución, siguiendo la guía enlazada abajo; evitar `curl | sh` sin revisión.
2. Copiar `fluent-bit.conf` a `/etc/fluent-bit/fluent-bit.conf` y copiar el `parsers.conf` empaquetado con Fluent Bit a `/etc/fluent-bit/parsers.conf`.
3. Montar `/var/lib/docker/containers` en modo lectura para el agente (en instalaciones nativas, conceder lectura al usuario del servicio mediante el grupo `docker` solo si la política local lo permite; pertenecer a ese grupo concede privilegios equivalentes a root). Alternativa preferible: enviar solo el journal y configurar el daemon Docker para reenviar sus logs por journald.
4. Guardar `OPENOBSERVE_BASIC_AUTH` en `/etc/default/fluent-bit`, como Base64 de `correo:contraseña` de la cuenta de ingesta. El valor Base64 no cifra la credencial: restringir el archivo con `root:root` y modo `0600`. No incluirla en Git, tickets ni capturas.
5. Asegurar que el servicio tenga permisos de lectura del journal y del fichero de entorno. Validar sintaxis con `fluent-bit --dry-run -c /etc/fluent-bit/fluent-bit.conf` si la versión instalada lo soporta; si no, ejecutar la validación en primer plano antes de habilitar el servicio.
6. Habilitar y arrancar `fluent-bit`; revisar `systemctl status fluent-bit` y `journalctl -u fluent-bit`.

El agente no puede leer los logs Docker de forma fiable si estos no usan `json-file` o si el usuario del servicio no tiene permisos. El bloque de Docker debe habilitarse solo después de comprobar el driver real y los permisos en cada nodo.

## Verificación operativa

- En cada nodo, revisar el estado del servicio y que no haya reintentos de salida ni errores de autenticación.
- En OpenObserve, confirmar la llegada de registros recientes en `cluster_logs` y `cluster_metrics` y comprobar que los campos identifican hostname, origen y hora.
- En el Pi 5, observar `docker stats` y `free -h` durante ingesta real, además de `df -h` sobre el SSD. El límite de 1 GiB es un techo, no consumo esperado ni memoria reservada; las búsquedas pesadas pueden acercar el proceso al tope y hacer que el kernel termine el contenedor.

## Fuentes oficiales

- [Variables de configuración de OpenObserve](https://openobserve.ai/docs/administration/configuration/environment-variables/)
- [Instalación de Fluent Bit para Linux](https://docs.fluentbit.io/manual/installation/downloads/linux)
- [Compatibilidad de plataformas de Fluent Bit](https://docs.fluentbit.io/manual/installation/downloads)
- [Input systemd de Fluent Bit](https://docs.fluentbit.io/manual/data-pipeline/inputs/systemd)
- [Inputs CPU y memoria](https://docs.fluentbit.io/manual/data-pipeline/inputs/cpu-metrics)
- [Variables de entorno de Fluent Bit](https://docs.fluentbit.io/manual/administration/configuring-fluent-bit/classic-mode/variables)
