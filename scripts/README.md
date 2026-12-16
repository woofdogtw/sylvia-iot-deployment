Sylvia-IoT Development Scripts
===============================

Scripts for quickly setting up a **Sylvia-IoT** development/test environment on a local machine.

### Prerequisites

- Docker (not needed for `--mq rumqttd` with SQLite)
- `curl`
- `sqlite3` (SQLite mode only): `sudo apt-get install sqlite3`

---

### Quick Start

```bash
# 1. Install components
./update.sh core               # or: ./update.sh router
./update.sh gui                # optional: web GUI (served at http://localhost:1080)
./update.sh lora-ifroglab      # optional: LoRa service
./update.sh app-demo           # optional: app-demo service
./update.sh plugin-lora        # optional: GUI plugin

# 2. Start services (also initializes platform data automatically)
./start.sh                     # SQLite + sylvia-iot-core (defaults)
./start.sh --db mongodb --bin router --with lora-ifroglab --gui
./start.sh --mq rumqttd        # no Docker: SQLite + built-in rumqttd

# 3. Stop services
./stop.sh
```

---

### Scripts

| Script        | Description                                                  |
|---------------|--------------------------------------------------------------|
| `update.sh`   | Install or upgrade components to latest versions             |
| `start.sh`    | Start all services                                           |
| `stop.sh`     | Stop all services                                            |
| `status.sh`   | Show status of all services and installed components         |
| `reset-db.sh` | Reset database to initial state                              |
| `init-api.sh` | Initialize platform data via REST API (also run by start.sh) |

---

### update.sh

Downloads the latest release from GitHub. Uses the `VERSION` file in each release to skip unnecessary downloads.

```bash
./update.sh <COMPONENT...>
```

| Component       | Description                                                                                       |
|-----------------|---------------------------------------------------------------------------------------------------|
| `core`          | sylvia-iot-core (auth + broker + coremgr + data)                                                  |
| `router`        | sylvia-router (core + router functionality)                                                       |
| `router-cli`    | sylvia-router CLI tool                                                                            |
| `coremgr-cli`   | sylvia-iot-coremgr CLI tool                                                                       |
| `lora-ifroglab` | LoRa iFrogLab gateway service                                                                     |
| `app-demo`      | Application demo service                                                                          |
| `gui`           | Sylvia-IoT web GUI — extracted to `static/`, served by the main binary at `http://localhost:1080` |
| `plugin-lora`   | GUI shell plugin: LoRa iFrogLab — extracted to `static/js/plugins/`                               |
| `plugin-app`    | GUI shell plugin: App Demo — extracted to `static/js/plugins/`                                    |

Version records are stored in `.versions/`. Supports `x86_64` and `arm64`.

---

### start.sh

```
./start.sh [--db sqlite|mongodb] [--bin core|router] [--mq amqp|mqtt|rumqttd] [--with SERVICE,...] [--gui] [--host HOSTNAME]
```

| Option   | Default     | Description                                                                                    |
|----------|-------------|------------------------------------------------------------------------------------------------|
| `--db`   | `sqlite`    | Database backend                                                                               |
| `--bin`  | `core`      | Main binary (`sylvia-iot-core` or `sylvia-router`)                                             |
| `--mq`   | `amqp`      | Message queues, see below                                                                      |
| `--with` | —           | Comma-separated optional services: `lora-ifroglab`, `app-demo`                                 |
| `--gui`  | —           | Serve installed GUI via `staticPath` (requires `./update.sh gui`)                              |
| `--host` | `localhost` | Hostname for GUI `config.js` URLs and OAuth2 redirect URIs (e.g. `router.sylvia-iot.internal`) |

**SQLite mode** starts: the message queues of `--mq` + sylvia-iot-core/router

**MongoDB mode** also starts MongoDB + Redis

| `--mq`    | Containers      | Internal channels, demo network/application and services                                                     |
|-----------|-----------------|--------------------------------------------------------------------------------------------------------------|
| `amqp`    | RabbitMQ + EMQX | AMQP (`amqp://localhost`)                                                                                    |
| `mqtt`    | EMQX            | MQTT (`mqtt://localhost`) with the EMQX superuser `sylvia-iot`, whose password is regenerated on every start |
| `rumqttd` | —               | MQTT (`mqtt://localhost`) with the rumqttd built in sylvia-iot-core/router                                   |

- `mqtt` and `rumqttd` inject `mqChannels` into `config.runtime.json5` and generate `config-<service>.runtime.json5` with MQTT URIs for the optional services.
- `rumqttd` is for demos and tests only: it has no accounts or ACLs, so passwords of networks and applications are not checked. It serves MQTT 5 on port 1883 only (no MQTTS), and stops the `sylvia-emqx` container because of the same ports.
- The demo network and application keep the `hostUri` of the first start. Run `./reset-db.sh` after changing `--mq`.

---

### reset-db.sh

```
./reset-db.sh [--db sqlite|mongodb]
```

- **SQLite**: deletes `test.db` and recreates it from `test.db.sql`
- **MongoDB**: drops `sylvia-iot-auth`, `sylvia-iot-broker`, `sylvia-iot-data` and re-runs `init-mongodb.js`

---

### Configuration Files

| File                         | Description                                                                                     |
|------------------------------|-------------------------------------------------------------------------------------------------|
| `versions.env`               | Docker image and component versions                                                             |
| `config.json5`               | sylvia-iot-core/router config (includes both SQLite and MongoDB settings, switched by `engine`) |
| `config-lora-ifroglab.json5` | LoRa iFrogLab service config                                                                    |
| `config-app-demo.json5`      | App Demo service config                                                                         |
| `emqx.conf`                  | EMQX broker configuration                                                                       |
| `rabbitmq.conf`              | RabbitMQ AMQPS configuration                                                                    |
| `certificates/`              | Demo CA (`sylvia-iot-ca.crt`) and server certificate for HTTPS, AMQPS and MQTTS                 |
| `test.db.sql`                | SQLite schema + seed data                                                                       |
| `init-mongodb.js`            | MongoDB seed data (idempotent mongosh script)                                                   |

`config.runtime.json5` (and `config-<service>.runtime.json5` for `--mq mqtt|rumqttd`) is generated at startup with EMQX credentials, the selected `engine` and MQ settings injected — do not edit manually.

---

### Default Credentials

| Service          | URL                                           | Credentials    |
|------------------|-----------------------------------------------|----------------|
| Sylvia-IoT + GUI | http://localhost:1080, https://localhost:1443 | admin / admin  |
| RabbitMQ         | http://localhost:15672                        | guest / guest  |
| EMQX Dashboard   | http://localhost:18083                        | admin / public |

### Default OAuth2 Clients

| Client ID        | Secret | Redirect URI                                |
|------------------|--------|---------------------------------------------|
| `public`         | —      | `/auth/oauth2/redirect`, `/#/auth/callback` |
| `sylvia-iot-gui` | —      | `/#/auth/callback`                          |

Each path is registered with `http://localhost:1080` and `https://localhost:1443`. With `--host`, `start.sh` also registers `http://HOSTNAME:1080` and `https://HOSTNAME:1443`.

---

### Docker Containers

| Container         | Image       | Ports             |
|-------------------|-------------|-------------------|
| `sylvia-rabbitmq` | `rabbitmq`  | 5671, 5672, 15672 |
| `sylvia-emqx`     | `emqx/emqx` | 1883, 8883, 18083 |
| `sylvia-mongodb`  | `mongo`     | 27017             |
| `sylvia-redis`    | `redis`     | 6379              |

Image versions are defined in [`versions.env`](versions.env).

RabbitMQ, MongoDB, and Redis containers are stopped but not removed. A RabbitMQ container created by earlier scripts has no AMQPS; remove it with `docker rm -f sylvia-rabbitmq` to enable AMQPS.
