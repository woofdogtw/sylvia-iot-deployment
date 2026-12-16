#!/bin/bash

# Sylvia-IoT Services Startup Script
#
# Usage: ./start.sh [OPTIONS]
#
# Options:
#   --db sqlite|mongodb   Database backend (default: sqlite)
#   --bin core|router     Main binary to run (default: core)
#   --mq amqp|mqtt|rumqttd
#                         Message queues (default: amqp)
#                           amqp:    RabbitMQ + EMQX; internal channels and demo services use AMQP
#                           mqtt:    EMQX only; internal channels and demo services use MQTT
#                           rumqttd: built-in rumqttd only (no Docker with sqlite); no MQ accounts
#   --with SERVICE,...    Optional services: lora-ifroglab, app-demo (comma-separated)
#   --gui                 Serve installed GUI via staticPath (requires: ./update.sh gui)
#   --host HOSTNAME       Hostname for GUI config.js URLs (default: localhost)

if [[ "$1" = "--help" || "$1" = "-h" ]]; then
    sed -n '2,/^[^#]/{ /^#/s/^# \?//p }' "$0"
    exit 0
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load centralized versions
source "$SCRIPT_DIR/versions.env"

DB_MODE="sqlite"
BIN_MODE="core"
MQ_MODE="amqp"
WITH_SERVICES=""
START_GUI=false
GUI_HOST="localhost"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --db) DB_MODE="$2"; shift 2 ;;
        --bin) BIN_MODE="$2"; shift 2 ;;
        --mq) MQ_MODE="$2"; shift 2 ;;
        --with) WITH_SERVICES="$2"; shift 2 ;;
        --gui) START_GUI=true; shift ;;
        --host) GUI_HOST="$2"; shift 2 ;;
        *) echo "Unknown option: $1"; exit 1 ;;
    esac
done

if [[ "$DB_MODE" != "sqlite" && "$DB_MODE" != "mongodb" ]]; then
    echo "Invalid --db value: $DB_MODE (use sqlite or mongodb)"
    exit 1
fi
if [[ "$BIN_MODE" != "core" && "$BIN_MODE" != "router" ]]; then
    echo "Invalid --bin value: $BIN_MODE (use core or router)"
    exit 1
fi
if [[ "$MQ_MODE" != "amqp" && "$MQ_MODE" != "mqtt" && "$MQ_MODE" != "rumqttd" ]]; then
    echo "Invalid --mq value: $MQ_MODE (use amqp, mqtt or rumqttd)"
    exit 1
fi

BINARY_NAME="sylvia-iot-core"
if [ "$BIN_MODE" = "router" ]; then
    BINARY_NAME="sylvia-router"
fi

CONFIG_FILE="$SCRIPT_DIR/config.json5"
RUNTIME_CONFIG="$SCRIPT_DIR/config.runtime.json5"

echo "======================================"
echo "Starting Sylvia-IoT Services"
echo "  DB:     $DB_MODE"
echo "  Binary: $BINARY_NAME"
echo "  MQ:     $MQ_MODE"
[ -n "$WITH_SERVICES" ] && echo "  With:   $WITH_SERVICES"
if $START_GUI; then
    echo "  GUI:    enabled (staticPath)"
    [ "$GUI_HOST" != "localhost" ] && echo "  Host:   $GUI_HOST"
fi
echo "======================================"

# Check Docker
if [[ "$MQ_MODE" = "rumqttd" && "$DB_MODE" = "sqlite" ]]; then
    echo "Docker is not required"
elif ! docker info > /dev/null 2>&1; then
    echo "Error: Docker is not running. Please start Docker first."
    exit 1
else
    echo "Docker is running"
fi

# Exits when a container cannot start, such as when its ports are used by other programs.
start_failed() {
    echo "Error: Could not start $1. Are its ports used by other programs?"
    exit 1
}

# run_container <name> <docker run arguments>: creates and starts a container, and removes the
# container if it cannot start.
run_container() {
    local name="$1"
    shift
    if ! docker run -d --name "$name" "$@" > /dev/null; then
        docker rm "$name" > /dev/null 2>&1 || true
        start_failed "$name"
    fi
}

# Start MongoDB + Redis (mongodb mode only)
if [ "$DB_MODE" = "mongodb" ]; then
    echo ""
    echo "Starting MongoDB..."
    if docker ps -a --format '{{.Names}}' | grep -q '^sylvia-mongodb$'; then
        if ! docker ps --format '{{.Names}}' | grep -q '^sylvia-mongodb$'; then
            docker start sylvia-mongodb > /dev/null || start_failed sylvia-mongodb
        fi
        echo "  MongoDB running"
    else
        run_container sylvia-mongodb \
            -p 27017:27017 \
            mongo:$MONGODB_VERSION
        echo "  MongoDB started"
    fi

    echo "Starting Redis..."
    if docker ps -a --format '{{.Names}}' | grep -q '^sylvia-redis$'; then
        if ! docker ps --format '{{.Names}}' | grep -q '^sylvia-redis$'; then
            docker start sylvia-redis > /dev/null || start_failed sylvia-redis
        fi
        echo "  Redis running"
    else
        run_container sylvia-redis \
            -p 6379:6379 \
            redis:$REDIS_VERSION-alpine
        echo "  Redis started"
    fi
fi

if [ "$MQ_MODE" = "amqp" ]; then
    # Start RabbitMQ
    echo ""
    echo "Starting RabbitMQ..."
    if docker ps -a --format '{{.Names}}' | grep -q '^sylvia-rabbitmq$'; then
        if docker ps --format '{{.Names}}' | grep -q '^sylvia-rabbitmq$'; then
            echo "  RabbitMQ already running"
        else
            docker start sylvia-rabbitmq > /dev/null || start_failed sylvia-rabbitmq
            echo "  RabbitMQ started"
        fi
        if ! docker inspect -f '{{range .Mounts}}{{.Destination}} {{end}}' sylvia-rabbitmq | grep -q '/conf/certs'; then
            echo "  Warning: AMQPS is disabled in this container. Remove it with 'docker rm -f sylvia-rabbitmq' to enable AMQPS"
        fi
    else
        run_container sylvia-rabbitmq \
            -p 5671:5671 \
            -p 5672:5672 \
            -p 15672:15672 \
            -v "$SCRIPT_DIR/rabbitmq.conf":"/etc/rabbitmq/rabbitmq.conf":ro \
            -v "$SCRIPT_DIR/certificates":"/conf/certs":ro \
            rabbitmq:$RABBITMQ_VERSION-management-alpine
        echo "  RabbitMQ started"
    fi
fi

if [ "$MQ_MODE" = "rumqttd" ]; then
    # The built-in rumqttd uses the ports of EMQX.
    if docker ps --format '{{.Names}}' 2>/dev/null | grep -q '^sylvia-emqx$'; then
        echo ""
        echo "Stopping EMQX for rumqttd..."
        docker stop sylvia-emqx > /dev/null
        echo "  EMQX stopped"
    fi
else
    # Start EMQX
    echo ""
    echo "Starting EMQX..."
    if docker ps --format '{{.Names}}' | grep -q '^sylvia-emqx$'; then
        echo "  EMQX already running"
    else
        docker rm sylvia-emqx > /dev/null 2>&1 || true
        run_container sylvia-emqx \
            -p 1883:1883 \
            -p 8883:8883 \
            -p 18083:18083 \
            -v "$SCRIPT_DIR/emqx.conf":"/opt/emqx/etc/emqx.conf" \
            -v "$SCRIPT_DIR/certificates":"/conf/certs":ro \
            emqx/emqx:$EMQX_VERSION
        echo "  EMQX started"
    fi
fi

# Waits for the EMQX API.
wait_emqx() {
    echo ""
    echo "Waiting for EMQX..."
    for i in {1..180}; do
        if curl -sf http://localhost:18083/api/v5/status > /dev/null 2>&1; then
            echo "  EMQX ready"
            return
        fi
        if [ $i -eq 180 ]; then
            echo "Error: EMQX did not become ready in time"
            echo "  Check logs: docker logs sylvia-emqx"
            exit 1
        fi
        sleep 1
    done
}

# Check if config already has EMQX API key
EXISTING_API_KEY=$(grep -oP '"apiKey": "\K[^"]+' "$CONFIG_FILE" || true)

if [ "$MQ_MODE" = "rumqttd" ]; then
    cp "$CONFIG_FILE" "$RUNTIME_CONFIG"
elif [ -n "$EXISTING_API_KEY" ]; then
    # Config already has EMQX credentials, use as-is
    echo ""
    echo "Using existing EMQX API key from config"
    EMQX_API_KEY="$EXISTING_API_KEY"
    EMQX_API_SECRET=$(grep -oP '"apiSecret": "\K[^"]+' "$CONFIG_FILE" || true)
    cp "$CONFIG_FILE" "$RUNTIME_CONFIG"
else
    # Wait for EMQX and create API key
    wait_emqx

    echo ""
    echo "Creating EMQX API key..."
    docker exec sylvia-emqx emqx eval 'emqx_mgmt_auth:delete(<<"coremgr">>).' > /dev/null 2>&1 || true
    EMQX_EVAL_RESULT=$(docker exec sylvia-emqx emqx eval \
        'emqx_mgmt_auth:create(<<"coremgr">>, true, infinity, #{}, <<"administrator">>).' 2>&1)

    EMQX_API_KEY=$(echo "$EMQX_EVAL_RESULT" | grep -oP 'api_key => <<"\K[^"]+')
    EMQX_API_SECRET=$(echo "$EMQX_EVAL_RESULT" | grep -oP 'api_secret => <<"\K[^"]+')

    if [ -z "$EMQX_API_KEY" ] || [ -z "$EMQX_API_SECRET" ]; then
        echo "Error: Could not create EMQX API key"
        echo "  Result: $EMQX_EVAL_RESULT"
        exit 1
    fi
    echo "  EMQX API key created"

    # Generate runtime config with injected credentials
    sed -e "s/\"apiKey\": \"\"/\"apiKey\": \"$EMQX_API_KEY\"/" \
        -e "s/\"apiSecret\": \"\"/\"apiSecret\": \"$EMQX_API_SECRET\"/" \
        "$CONFIG_FILE" > "$RUNTIME_CONFIG"
fi

if [ "$DB_MODE" = "mongodb" ]; then
    sed -i 's/"engine": "sqlite"/"engine": "mongodb"/g' "$RUNTIME_CONFIG"
fi

# MQTT URL of the internal channels of broker and data (default: amqp://localhost)
MQ_URL=""
if [ "$MQ_MODE" = "mqtt" ]; then
    # A superuser for the internal channels, with a new password for every start
    [ -n "$EXISTING_API_KEY" ] && wait_emqx
    echo ""
    echo "Creating EMQX user for internal channels..."
    MQTT_USER="sylvia-iot"
    MQTT_PASSWORD=$(openssl rand -hex 16)
    EMQX_USERS_API="http://localhost:18083/api/v5/authentication/password_based:built_in_database/users"
    HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$EMQX_USERS_API" \
        -u "$EMQX_API_KEY:$EMQX_API_SECRET" \
        -H "Content-Type: application/json" \
        -d "{\"user_id\":\"$MQTT_USER\",\"password\":\"$MQTT_PASSWORD\",\"is_superuser\":true}")
    if [ "$HTTP_CODE" = "409" ]; then
        HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -X PUT "$EMQX_USERS_API/$MQTT_USER" \
            -u "$EMQX_API_KEY:$EMQX_API_SECRET" \
            -H "Content-Type: application/json" \
            -d "{\"password\":\"$MQTT_PASSWORD\",\"is_superuser\":true}")
    fi
    if [ "$HTTP_CODE" != "200" ] && [ "$HTTP_CODE" != "201" ]; then
        echo "Error: Could not create EMQX user $MQTT_USER ($HTTP_CODE)"
        exit 1
    fi
    echo "  EMQX user created: $MQTT_USER"
    MQ_URL="mqtt://$MQTT_USER:$MQTT_PASSWORD@localhost"
elif [ "$MQ_MODE" = "rumqttd" ]; then
    sed -i 's/"mqtt": "emqx"/"mqtt": "rumqttd"/' "$RUNTIME_CONFIG"
    MQ_URL="mqtt://localhost"
fi
if [ -n "$MQ_URL" ]; then
    CH="{ \"url\": \"$MQ_URL\" }"
    BROKER_CH="\"mqChannels\": { \"unit\": $CH, \"application\": $CH, \"network\": $CH, \"device\": $CH, \"deviceRoute\": $CH, \"networkRoute\": $CH },"
    DATA_CH="\"mqChannels\": { \"broker\": $CH, \"coremgr\": $CH },"
    sed -i -e "s|^    \"broker\": {|&\n        $BROKER_CH|" \
        -e "s|^    \"data\": {|&\n        $DATA_CH|" "$RUNTIME_CONFIG"
fi

if $START_GUI; then
    if [ ! -d "$SCRIPT_DIR/static" ]; then
        echo "  static/ not found, installing GUI..."
        "$SCRIPT_DIR/update.sh" gui
    fi
    # Install GUI plugins for optional services
    if [ -n "$WITH_SERVICES" ]; then
        PLUGIN_ARGS=""
        echo "$WITH_SERVICES" | grep -q "lora-ifroglab" && PLUGIN_ARGS="$PLUGIN_ARGS plugin-lora"
        echo "$WITH_SERVICES" | grep -q "app-demo" && PLUGIN_ARGS="$PLUGIN_ARGS plugin-app"
        if [ -n "$PLUGIN_ARGS" ]; then
            echo "  Installing GUI plugins..."
            "$SCRIPT_DIR/update.sh" $PLUGIN_ARGS
        fi
    fi
    # Update hostname in GUI config.js
    if [ "$GUI_HOST" != "localhost" ]; then
        GUI_CONFIG="$SCRIPT_DIR/static/js/config.js"
        # Normalize any previous host back to localhost, then apply new host
        sed -i "s|://[a-zA-Z0-9._-]*:|://localhost:|g" "$GUI_CONFIG"
        sed -i "s|://localhost|://$GUI_HOST|g" "$GUI_CONFIG"
        echo "  GUI host: $GUI_HOST"
    fi
    sed -i 's|"server": {|"server": {\n        "staticPath": "static",|' "$RUNTIME_CONFIG"
    echo "  Runtime config generated (engine: $DB_MODE, staticPath)"
else
    echo "  Runtime config generated (engine: $DB_MODE)"
fi

# Check main binary
if [ ! -f "$SCRIPT_DIR/$BINARY_NAME" ]; then
    echo ""
    echo "$BINARY_NAME not found, installing..."
    "$SCRIPT_DIR/update.sh" "$BIN_MODE"
fi

# Setup database
echo ""
if [ "$DB_MODE" = "sqlite" ]; then
    if ! command -v sqlite3 &> /dev/null; then
        echo "Error: sqlite3 is not installed."
        echo "  Ubuntu/Debian: sudo apt-get install sqlite3"
        exit 1
    fi
    DB_FILE="$SCRIPT_DIR/test.db"
    if [ ! -f "$DB_FILE" ]; then
        echo "Creating SQLite database..."
        sqlite3 "$DB_FILE" < "$SCRIPT_DIR/test.db.sql"
        echo "  Database created"
    else
        echo "SQLite database exists"
    fi
else
    echo "Waiting for MongoDB..."
    for i in {1..30}; do
        if docker exec sylvia-mongodb mongosh --quiet --eval "db.adminCommand('ping')" > /dev/null 2>&1; then
            echo "  MongoDB ready"
            break
        fi
        if [ $i -eq 30 ]; then
            echo "Error: MongoDB did not become ready in time"
            exit 1
        fi
        sleep 1
    done
    # Only seed if admin user does not exist yet
    ADMIN_EXISTS=$(docker exec sylvia-mongodb mongosh --quiet --eval \
        "use('sylvia-iot-auth'); db.user.countDocuments({userId:'admin'})" 2>/dev/null || echo "0")
    if [ "$ADMIN_EXISTS" = "0" ]; then
        echo "Initializing MongoDB seed data..."
        docker exec -i sylvia-mongodb mongosh < "$SCRIPT_DIR/init-mongodb.js" > /dev/null
        echo "  MongoDB initialized"
    else
        echo "MongoDB seed data exists"
    fi
fi

# Stop existing main processes if running. Both main binaries use port 1080.
for name in sylvia-iot-core sylvia-router; do
    MAIN_PID_FILE="$SCRIPT_DIR/${name}.pid"
    if [ -f "$MAIN_PID_FILE" ] && kill -0 "$(cat "$MAIN_PID_FILE")" 2>/dev/null; then
        echo ""
        echo "Stopping existing $name (PID: $(cat "$MAIN_PID_FILE"))..."
        kill "$(cat "$MAIN_PID_FILE")" 2>/dev/null || true
        for i in {1..10}; do
            kill -0 "$(cat "$MAIN_PID_FILE")" 2>/dev/null || break
            sleep 1
        done
    fi
done
PID_FILE="$SCRIPT_DIR/${BINARY_NAME}.pid"

# Start main binary
echo ""
if curl -s http://localhost:1080/version > /dev/null 2>&1; then
    echo "Error: Port 1080 is used by another program."
    exit 1
fi
echo "Starting $BINARY_NAME..."
cd "$SCRIPT_DIR"
nohup ./"$BINARY_NAME" -f "$RUNTIME_CONFIG" > "${BINARY_NAME}.log" 2>&1 &
echo $! > "$PID_FILE"
echo "  PID: $(cat "$PID_FILE")  Log: ${BINARY_NAME}.log"

# Wait for API
echo ""
echo "Waiting for $BINARY_NAME API..."
for i in {1..30}; do
    if ! kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
        echo "Error: $BINARY_NAME exited"
        echo "  Check: $SCRIPT_DIR/${BINARY_NAME}.log"
        exit 1
    fi
    if curl -s http://localhost:1080/version > /dev/null 2>&1; then
        echo "  API ready"
        break
    fi
    if [ $i -eq 30 ]; then
        echo "Warning: API may not be ready yet"
        echo "  Check: tail -f $SCRIPT_DIR/${BINARY_NAME}.log"
    fi
    sleep 1
done

# Initialize platform data (unit, network, application)
BASE_URL="http://localhost:1080"
MQ_PASSWORD="password"
HOST_URI="amqp://localhost"
[ "$MQ_MODE" != "amqp" ] && HOST_URI="mqtt://localhost"

echo ""
echo "Initializing platform data..."

REDIRECT_URI="http%3A%2F%2Flocalhost%3A1080%2Fauth%2Foauth2%2Fredirect"
# PKCE (S256) with base64url values without padding
CODE_VERIFIER=$(openssl rand 32 | base64 | tr '+/' '-_' | tr -d '=\n')
CODE_CHALLENGE=$(printf '%s' "$CODE_VERIFIER" | openssl dgst -sha256 -binary | base64 | tr '+/' '-_' | tr -d '=\n')
LOGIN_STATE="response_type%3Dcode%26client_id%3Dpublic%26redirect_uri%3D${REDIRECT_URI}%26code_challenge%3D${CODE_CHALLENGE}%26code_challenge_method%3DS256"

# Step 1: Login to get session_id
SESSION_ID=$(curl -s -D - -o /dev/null -X POST "$BASE_URL/auth/oauth2/login" \
    -d "state=${LOGIN_STATE}&account=admin&password=admin" \
    | grep -oP 'session_id=\K[^&;]+' | tr -d '\r')

# Step 2: Authorize to get code
AUTH_CODE=$(curl -s -D - -o /dev/null -X POST "$BASE_URL/auth/oauth2/authorize" \
    -d "allow=yes&session_id=${SESSION_ID}&client_id=public&response_type=code&redirect_uri=${REDIRECT_URI}&code_challenge=${CODE_CHALLENGE}&code_challenge_method=S256" \
    | grep -oP 'code=\K[^&\s]+' | tr -d '\r')

# Step 3: Exchange code for token
TOKEN_RESPONSE=$(curl -s -X POST "$BASE_URL/auth/oauth2/token" \
    -d "grant_type=authorization_code&code=${AUTH_CODE}&redirect_uri=${REDIRECT_URI}&client_id=public&code_verifier=${CODE_VERIFIER}")
ACCESS_TOKEN=$(echo "$TOKEN_RESPONSE" | grep -o '"access_token":"[^"]*"' | cut -d'"' -f4)

if [ -n "$ACCESS_TOKEN" ]; then
    AUTH_HEADER="Authorization: Bearer $ACCESS_TOKEN"

    # Register redirect URIs of the GUI host
    if [ "$GUI_HOST" != "localhost" ]; then
        REDIRECTS=""
        CALLBACKS=""
        for origin in http://localhost:1080 https://localhost:1443 "http://$GUI_HOST:1080" "https://$GUI_HOST:1443"; do
            REDIRECTS="$REDIRECTS,\"$origin/auth/oauth2/redirect\""
            CALLBACKS="$CALLBACKS,\"$origin/#/auth/callback\""
        done
        REDIRECTS="${REDIRECTS#,}"
        CALLBACKS="${CALLBACKS#,}"
        for item in "public|$REDIRECTS,$CALLBACKS" "sylvia-iot-gui|$CALLBACKS"; do
            HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -X PATCH \
                "$BASE_URL/auth/api/v1/client/${item%%|*}" \
                -H "Content-Type: application/json" \
                -H "$AUTH_HEADER" \
                -d "{\"data\":{\"redirectUris\":[${item#*|}]}}")
            if [ "$HTTP_CODE" = "204" ]; then
                echo "  Redirect URIs registered: ${item%%|*} ($GUI_HOST)"
            else
                echo "  Warning: Could not register redirect URIs of ${item%%|*} ($HTTP_CODE)"
            fi
        done
    fi

    # Create unit: demo
    UNIT_RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "$BASE_URL/coremgr/api/v1/unit" \
        -H "Content-Type: application/json" \
        -H "$AUTH_HEADER" \
        -d '{"data":{"code":"demo","name":"Demo Unit"}}')
    HTTP_CODE=$(echo "$UNIT_RESPONSE" | tail -1)
    BODY=$(echo "$UNIT_RESPONSE" | head -1)

    if [ "$HTTP_CODE" = "200" ] || [ "$HTTP_CODE" = "201" ]; then
        UNIT_ID=$(echo "$BODY" | grep -o '"unitId":"[^"]*"' | cut -d'"' -f4)
        echo "  Unit created: demo"
    else
        UNIT_ID=$(curl -s "$BASE_URL/coremgr/api/v1/unit/list?contains=demo" \
            -H "$AUTH_HEADER" | grep -o '"unitId":"[^"]*","code":"demo"' | cut -d'"' -f4)
        echo "  Unit exists: demo"
    fi

    if [ -n "$UNIT_ID" ]; then
        # Create network: lora-ifroglab
        NET_RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "$BASE_URL/coremgr/api/v1/network" \
            -H "Content-Type: application/json" \
            -H "$AUTH_HEADER" \
            -d "{\"data\":{\"code\":\"lora-ifroglab\",\"unitId\":\"$UNIT_ID\",\"hostUri\":\"$HOST_URI\",\"name\":\"LoRa iFrogLab\"}}")
        HTTP_CODE=$(echo "$NET_RESPONSE" | tail -1)
        BODY=$(echo "$NET_RESPONSE" | head -1)
        if [ "$HTTP_CODE" = "200" ] || [ "$HTTP_CODE" = "201" ]; then
            NET_ID=$(echo "$BODY" | grep -o '"networkId":"[^"]*"' | cut -d'"' -f4)
            curl -s -X PATCH "$BASE_URL/coremgr/api/v1/network/$NET_ID" \
                -H "Content-Type: application/json" \
                -H "$AUTH_HEADER" \
                -d "{\"data\":{\"password\":\"$MQ_PASSWORD\"}}" > /dev/null
            echo "  Network created: lora-ifroglab"
        else
            echo "  Network exists: lora-ifroglab"
        fi

        # Create application: test-app
        APP_RESPONSE=$(curl -s -w "\n%{http_code}" -X POST "$BASE_URL/coremgr/api/v1/application" \
            -H "Content-Type: application/json" \
            -H "$AUTH_HEADER" \
            -d "{\"data\":{\"code\":\"test-app\",\"unitId\":\"$UNIT_ID\",\"hostUri\":\"$HOST_URI\",\"name\":\"App Demo\"}}")
        HTTP_CODE=$(echo "$APP_RESPONSE" | tail -1)
        BODY=$(echo "$APP_RESPONSE" | head -1)
        if [ "$HTTP_CODE" = "200" ] || [ "$HTTP_CODE" = "201" ]; then
            APP_ID=$(echo "$BODY" | grep -o '"applicationId":"[^"]*"' | cut -d'"' -f4)
            curl -s -X PATCH "$BASE_URL/coremgr/api/v1/application/$APP_ID" \
                -H "Content-Type: application/json" \
                -H "$AUTH_HEADER" \
                -d "{\"data\":{\"password\":\"$MQ_PASSWORD\"}}" > /dev/null
            echo "  Application created: test-app"
        else
            echo "  Application exists: test-app"
        fi
    fi
else
    echo "  Warning: Could not authenticate, skipping platform init"
fi

# Start optional services
if [ -n "$WITH_SERVICES" ]; then
    echo ""
    IFS=',' read -ra SERVICES <<< "$WITH_SERVICES"
    for service in "${SERVICES[@]}"; do
        service="$(echo "$service" | tr -d ' ')"
        if [ ! -f "$SCRIPT_DIR/$service" ]; then
            echo "$service not found, installing..."
            "$SCRIPT_DIR/update.sh" "$service"
        fi
        SVC_PID_FILE="$SCRIPT_DIR/${service}.pid"
        if [ -f "$SVC_PID_FILE" ] && kill -0 "$(cat "$SVC_PID_FILE")" 2>/dev/null; then
            kill "$(cat "$SVC_PID_FILE")" 2>/dev/null || true
            sleep 1
        fi
        SVC_CONFIG=""
        if [ -f "$SCRIPT_DIR/config-${service}.json5" ]; then
            SVC_CONFIG="-f $SCRIPT_DIR/config-${service}.json5"
            if [ "$MQ_MODE" != "amqp" ]; then
                # MQTT has no virtual hosts
                sed 's|"mqUri": "amqp://\([^@]*@localhost\)/[^"]*"|"mqUri": "mqtt://\1"|' \
                    "$SCRIPT_DIR/config-${service}.json5" > "$SCRIPT_DIR/config-${service}.runtime.json5"
                SVC_CONFIG="-f $SCRIPT_DIR/config-${service}.runtime.json5"
            fi
        fi
        echo "Starting $service..."
        nohup "$SCRIPT_DIR/$service" $SVC_CONFIG > "$SCRIPT_DIR/${service}.log" 2>&1 &
        echo $! > "$SVC_PID_FILE"
        echo "  PID: $(cat "$SVC_PID_FILE")  Log: ${service}.log"
    done
fi


echo ""
echo "======================================"
echo "All Services Started"
echo "======================================"
echo ""
echo "Credentials:  admin / admin"
$START_GUI && echo "GUI:  http://$GUI_HOST:1080, https://$GUI_HOST:1443"
echo ""
echo "To stop: ./stop.sh"
