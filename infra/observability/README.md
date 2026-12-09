# Observabilidad local del MiniCluster

## Arquitectura

- OpenObserve se ejecuta en `rpi-05` (`192.168.50.1`) en modo local, con datos persistentes en el SSD del nodo.
- El puerto `5080` escucha solo en la interfaz de la LAN del clúster.
- Fluent Bit se instala como servicio nativo en los nodos: `rpi-02`, `rpi-03` y `jetson-01/02/03`. No se instala en el gateway durante esta fase para reducir su carga; puede añadirse después de medir el servicio central.
- Cada agente envía el journal y los logs JSON de Docker a `cluster_logs`; las muestras de CPU y RAM se envían cada 30 segundos a `cluster_metrics`.

## Límites y almacenamiento

Compose aplica `mem_limit: 1536m`, `cpus: 1.0` y `pids_limit: 256`. Esto limita el contenedor, pero no constituye una garantía absoluta de que el host nunca tenga presión de memoria/CPU: el kernel y los demás servicios comparten el equipo.

Se desactivan las cachés de memoria y disco, se limita cada memtable a 128 MB y el total a 256 MB, y se desactiva el modo rápido de compactación. La retención de 30 días es una política de borrado, no una cuota dura del volumen: el consumo real depende del caudal de logs y del ciclo de compactación. Mantener el directorio `data` en el SSD evita escribir en la microSD; vigilar el espacio disponible.

## Preparar el servidor en rpi-05

Desde la carpeta `infra/observability/openobserve` del repositorio:

1. Crear la configuración local: `cp .env.example .env`.
2. Editar `.env` y sustituir la contraseña de ejemplo por una contraseña larga y aleatoria. No copiar `.env` al repositorio ni compartir la contraseña de administrador con los agentes.
3. Crear `data` en un volumen del SSD del Pi 5, o confirmar que la carpeta del repositorio ya reside en dicho volumen.
4. Comprobar la configuración y arrancar: `docker compose config -q` y `docker compose up -d`.
5. Consultar `docker stats openobserve` y `docker compose logs --tail=100 openobserve`. UI e ingesta: `http://192.168.50.1:5080`.
6. Crear en OpenObserve una cuenta de ingesta separada y con permisos mínimos. La contraseña debe ser distinta de la cuenta raíz.

El `latest` mantiene la propuesta original, pero puede cambiar entre despliegues. Antes de actualizar, respaldar `data` y anotar la versión desplegada; para producción estable, fijar un tag probado.

## Instalar Fluent Bit en los nodos

La URL `https://githubusercontent.com` del borrador no es un instalador. La guía oficial publica paquetes por distribución y arquitectura y un script de ayuda en `https://raw.githubusercontent.com/fluent/fluent-bit/master/install.sh`; ese script debe revisarse antes de ejecutarlo. La guía oficial también advierte que sistemas antiguos pueden requerir paquetes propios o compilación. En particular, validar la versión de Ubuntu y GLIBC de cada Jetson Nano antes de instalar; no desplegar a ciegas el paquete actual en una imagen antigua.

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
- En el Pi 5, observar `docker stats` y `free -h` durante ingesta real, además de `df -h` sobre el SSD. El límite de 1.5 GiB evita que el contenedor crezca sin límite, pero no predice su rendimiento ni garantiza una cifra fija de RAM en reposo.

## Fuentes oficiales

- [Variables de configuración de OpenObserve](https://openobserve.ai/docs/administration/configuration/environment-variables/)
- [Instalación de Fluent Bit para Linux](https://docs.fluentbit.io/manual/installation/downloads/linux)
- [Compatibilidad de plataformas de Fluent Bit](https://docs.fluentbit.io/manual/installation/downloads)
- [Input systemd de Fluent Bit](https://docs.fluentbit.io/manual/data-pipeline/inputs/systemd)
- [Inputs CPU y memoria](https://docs.fluentbit.io/manual/data-pipeline/inputs/cpu-metrics)
- [Variables de entorno de Fluent Bit](https://docs.fluentbit.io/manual/administration/configuring-fluent-bit/classic-mode/variables)
