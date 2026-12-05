Sylvia-IoT Deployments
======================

Deployment toolkit for the [Sylvia-IoT](https://github.com/woofdogtw/sylvia-iot-core) IoT platform. Four deployment methods for different environments:

| Method | Use Case | Config |
|--------|----------|--------|
| [scripts/](scripts/) | Local dev/test with native binaries (SQLite or MongoDB) | CLI options |
| [systemd/](systemd/) | Production on Ubuntu/Debian with systemd (supports `sylvia-router`) | CLI options |
| [compose/](compose/) | Docker Compose for NAS, Portainer, or any Docker host | `.env` file |
| [kustomize/](kustomize/) | Kubernetes with Kustomize (k3s, minikube, EKS, GKE, etc.) | `settings.env` file |

### Notes

- **`sylvia-router`** manages host network interfaces and is only supported in `scripts/` and `systemd/`.
- `compose/` and `kustomize/` deploy `sylvia-iot-core` (auth + broker + coremgr + data as one process).
- All methods automatically initialize platform data (admin user, OAuth2 clients, demo unit/network/application).

### Upgrading from Sylvia-IoT 0.4

- **PKCE**: all OAuth2 clients must use PKCE with `S256` in the authorization code flow. Scripts and programs of your own that log in with `/auth/oauth2/*` need `code_challenge`, `code_challenge_method` and `code_verifier`.
- **MQTT 5**: MQTT brokers must support MQTT 5. EMQX supports it by default.
- **Login limits**: the login page locks accounts after 5 consecutive failures and limits each IP address to 20 attempts per minute. `compose/` and `kustomize/` trust their reverse proxies with `AUTH_LOGIN_TRUSTED_PROXIES` to read client addresses from `X-Forwarded-For`.
- **MongoDB 9.0**: follow the MongoDB upgrade procedure (feature compatibility version) before using existing data with the new image.
- **SQLite**: new tables are created at startup. Existing tables need the following changes with the services stopped (login sessions and authorization codes are temporary data):
  ```sql
  -- auth
  DROP TABLE IF EXISTS authorization_code;
  DROP TABLE IF EXISTS login_session;
  -- broker
  ALTER TABLE application ADD COLUMN format TEXT NOT NULL DEFAULT 'json';
  ALTER TABLE network ADD COLUMN format TEXT NOT NULL DEFAULT 'json';
  ```

### Default Credentials

- **Admin**: admin / admin
- **RabbitMQ management**: guest / guest
- **EMQX dashboard**: admin / public
