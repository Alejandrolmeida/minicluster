# Observabilidad local del MiniCluster

## Arquitectura desplegada

- OpenObserve corre en `rpi-05` (`192.168.50.1`) con los datos en el SSD y escucha en `192.168.50.1:5080`; no se publica en otras interfaces. La imagen ARM64 queda fijada por digest para evitar actualizaciones inesperadas.
- El contenedor declara un máximo de memoria de 1 GiB, 1 CPU y 256 procesos. El máximo es un techo, no memoria reservada. Tras más de dos horas de uso continuo se observan aproximadamente 487 MiB y 0,4% de CPU; `/healthz` responde HTTP 200 y DNS, firewall del gateway y Home Assistant continúan activos.
- Fluent Bit 5.1.5 recoge el journal y, donde corresponde, logs JSON de Docker permitidos. Envía logs a `cluster_logs` y muestras CPU/RAM cada 30 segundos a `cluster_metrics`, etiquetadas con el nombre del nodo. `fluent-bit.conf` es la configuración base para journal y métricas; `fluent-bit.jetson.conf` es una plantilla con allowlist para logs Docker.
- En `rpi-02` y `rpi-03` el agente corre como servicio nativo. En las Jetson corre en el contenedor oficial de Fluent Bit: Ubuntu 18.04 no tiene paquetes oficiales actuales, y el contenedor permite leer los logs con montajes de solo lectura y reiniciarse con Docker sin requerir cambios de red ni elevación de privilegios en el host.
- No se instala agente en `rpi-05` durante esta fase para reducir trabajo adicional en el gateway. Los cinco nodos secundarios (`rpi-02`, `rpi-03`, `jetson-01/02/03`) ya aparecen en ambos streams.
- El dashboard `MiniCluster · Estado operativo` está guardado en OpenObserve (ID `7536547316010844160`) y muestra eventos por nodo, CPU media, uso de memoria, prioridad alta y hora de la última muestra por nodo.
- Hay seis alertas activas en OpenObserve: una por nodo cuando faltan muestras durante tres minutos y otra para eventos systemd de prioridad 0–3. Las seis se han evaluado como normales mientras los cinco nodos reportan y no hay eventos críticos. El estado se consulta en OpenObserve; no se ha configurado correo, Telegram, Discord ni otro destino externo.

## Topes y almacenamiento

OpenObserve usa `mem_limit: 1g`, `cpus: 1.0` y `pids_limit: 256`. El kernel debe exponer el controlador de memoria de cgroups; se habilitó en `rpi-05` y se reinició el nodo con autorización. El valor efectivo se confirma con `docker inspect` y es `1073741824` bytes.

Se desactivaron las cachés de memoria y disco, las memtables están limitadas a 64 MiB cada una y 128 MiB en total, la cola a 32 MiB y la retención a 30 días. La retención es una política de borrado, no una cuota dura de disco; se debe vigilar el espacio del SSD.

Cada contenedor de Fluent Bit en Jetson tiene topes efectivos de 128 MiB, 0,25 CPU y 64 procesos. La medición actual oscila entre 30 y 40 MiB y menos de 0,4% de CPU. Los registros del host se montan en solo lectura; el contenedor no usa `--privileged`, pierde todas las capacidades y tiene raíz de solo lectura. El pequeño directorio de estado persistente es propiedad del usuario y del grupo `docker` para permitir que el agente guarde cursores y cola.

## Instalación y configuración en el servidor

En `rpi-05`, desde `infra/observability/openobserve`:

1. Crear `.env` a partir de `.env.example` y sustituir la contraseña por una contraseña larga y aleatoria. El archivo remoto `/home/alejandrolmeida/openobserve/.env` tiene modo `0600`; no se debe copiar al repositorio.
2. Confirmar que `data` reside en el SSD.
3. Validar con `docker compose config -q` y arrancar con `docker compose up -d`.
4. Confirmar `docker inspect --format '{{.HostConfig.Memory}}' openobserve` mayor que cero, `docker stats openobserve` y `curl http://192.168.50.1:5080/healthz`.

OpenObserve usa una credencial de ingesta separada de la cuenta raíz. Solo su token de ingesta se provisiona a los agentes; no se distribuye la contraseña de administrador.

## Instalación de agentes

### RPi 2 (`rpi-02`)

Fluent Bit 5.1.5 está instalado desde el repositorio Raspbian Bookworm con la clave oficial verificada. El nodo usa journald como driver de Docker, por lo que el input del journal ya recoge sus mensajes de contenedores; se instala la configuración base sin el input duplicado de archivos JSON. El servicio está habilitado al arranque y usa `/etc/default/fluent-bit` con modo `0600` y propietario `root:root`.

### RPi 3 (`rpi-03`)

Raspbian Trixie/ARMv7 todavía no tiene paquete en el repositorio oficial de Fluent Bit. Se extrajo el paquete oficial `fluent-bit_5.1.5_armhf.deb` de Raspbian Bookworm después de verificar SHA-256 `6d367dad2a41fef12f1c1549af420000b11fc5d9400650b0041bbbd949cfa2a5`; sus bibliotecas compartidas se resolvieron con las bibliotecas actuales del nodo y `libpq5` de Trixie. El binario y la unidad systemd quedaron instalados en `/opt/fluent-bit` y `/lib/systemd/system/fluent-bit.service`, respectivamente. El servicio está activo y habilitado al arranque.

### Jetson Nano 1–3

Se usa la imagen oficial multi-arquitectura `fluent/fluent-bit:5.1.5`, fijada al digest `sha256:25435e66b8da34975a615979e1297163f93690011d4d1900b6fa542e84ffb35f`. El script `fluent-bit/run-jetson-container.sh` instala el contenedor con límites de recursos, reinicio `unless-stopped` y los montajes de logs en solo lectura.

Copiar `fluent-bit.jetson.conf` a `~/.config/fluent-bit/fluent-bit.jetson.conf`, junto con `parsers.conf` de Fluent Bit 5.1.5 y `run-jetson-container.sh` en `~/.config/fluent-bit/`. Crear `cluster.env` con estas dos variables y ejecutar el script:

```dotenv
NODE_NAME=jetson-01
OPENOBSERVE_BASIC_AUTH=<Base64 de correo:token-de-ingesta>
```

Cambiar `NODE_NAME` por el nombre del nodo. Restringir `cluster.env` a modo `0600`. El Base64 no cifra el token. La credencial actual se guarda localmente y nunca debe copiarse a Git, incidencias o capturas.

El script construye `fluent-bit.runtime.conf` con una allowlist de los contenedores Cloudflared y Redis actualmente presentes y luego arranca Fluent Bit. No añade rutas genéricas de `/var/lib/docker/containers/*`.

El usuario de Jetson pertenece al grupo `docker`, que tiene privilegios equivalentes a root. El contenedor solo monta los directorios de logs como lectura y solo escribe su estado bajo `~/.local/share/fluent-bit`.

El script `fluent-bit/run-jetson-container.sh` genera una configuración efectiva al arrancar y solo permite los logs Docker de los contenedores de infraestructura Cloudflared y Redis. Los contenedores del MCP jurídico y del trabajador Codex quedan fuera: sus logs pueden incluir hechos de expedientes, extractos documentales, prompts o credenciales. Los contenedores nuevos quedan excluidos por defecto; añade únicamente los nombres de servicios que hayas revisado como seguros a la lista permitida del script. Al recrear Cloudflared o Redis, vuelve a ejecutar el script para registrar los nuevos IDs.

### Nombres y autenticación

En RPi 2 y 3, `NODE_NAME` y `OPENOBSERVE_BASIC_AUTH` se guardan en `/etc/default/fluent-bit` con modo `0600` y propietario `root:root`. En Jetson se guardan en `~/.config/fluent-bit/cluster.env`, propiedad del usuario y modo `0600`. El token es de ingesta; los agentes no pueden consultar o administrar OpenObserve.

## Comprobaciones y operación

- En OpenObserve, consultar `cluster_logs` y `cluster_metrics` en una ventana reciente y confirmar los nombres `rpi-02`, `rpi-03`, `jetson-01`, `jetson-02` y `jetson-03`.
- Abrir el dashboard `MiniCluster · Estado operativo` y comprobar que las cinco tablas muestran filas recientes.
- Revisar **Alerts** para comprobar el estado de las reglas `cluster_node_missing_*` y `cluster_system_critical_logs`. Los nodos actualmente presentes no deben generar alertas de ausencia.
- En Pi 2 y Pi 3: `systemctl status fluent-bit`, `journalctl -u fluent-bit` y `systemctl is-enabled fluent-bit`.
- En Jetson: `docker inspect fluent-bit`, `docker stats fluent-bit` y `docker logs fluent-bit`. Verificar que `~/.config/fluent-bit/fluent-bit.runtime.conf` contiene únicamente los IDs permitidos de Cloudflared/Redis y nunca rutas genéricas para todo Docker. El reinicio automático está configurado como `unless-stopped`.
- El servidor central se mantiene bajo observación: revisar `docker stats openobserve`, `free -h`, `df -h` y `/healthz`. Las búsquedas pesadas pueden acercar el proceso al tope de 1 GiB y hacer que el kernel termine el contenedor.

La retención de OpenObserve es de 30 días. No equivale a una cuota máxima de disco; revisar el espacio del SSD en `rpi-05`. La recogida permanece en la LAN y no depende de servicios cloud.

## Fuentes oficiales

- [Variables de configuración de OpenObserve](https://openobserve.ai/docs/administration/configuration/environment-variables/)
- [Instalación de Fluent Bit para Linux](https://docs.fluentbit.io/manual/installation/downloads/linux)
- [Compatibilidad de plataformas de Fluent Bit](https://docs.fluentbit.io/manual/installation/downloads)
- [Input systemd de Fluent Bit](https://docs.fluentbit.io/manual/data-pipeline/inputs/systemd)
- [Inputs CPU y memoria](https://docs.fluentbit.io/manual/data-pipeline/inputs/cpu-metrics)
- [Filtro record_modifier](https://docs.fluentbit.io/manual/data-pipeline/filters/record-modifier)
- [Variables de entorno de Fluent Bit](https://docs.fluentbit.io/manual/administration/configuring-fluent-bit/classic-mode/variables)
