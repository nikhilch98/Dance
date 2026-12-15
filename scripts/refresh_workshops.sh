#!/bin/bash

# Workshop Refresh Script
# Runs every 6 hours via cron job to update workshop data from various studios

# Set script directory and project root
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Change to project root directory
cd "$PROJECT_ROOT"

# Only one refresh at a time: two overlapping runs would both rewrite the same studios.
if command -v flock >/dev/null 2>&1; then
    exec 9>/tmp/nachna-refresh.lock
    if ! flock -n 9; then
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] Another workshop refresh is already running; skipping this run"
        exit 0
    fi
fi

# Create log file with timestamp
LOG_FILE="$PROJECT_ROOT/logs/workshop_refresh_$(date +%Y%m%d_%H%M%S).log"
mkdir -p "$PROJECT_ROOT/logs"

# Load environment variables if .env file exists. KEY=VALUE lines are exported literally,
# without shell evaluation (sourcing the file would break on values with &, $ or spaces,
# e.g. MongoDB URIs). Variables already set (e.g. by systemd's EnvironmentFile) win.
if [ -f "$PROJECT_ROOT/.env" ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] Loading environment variables from .env file" | tee -a "$LOG_FILE"
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%$'\r'}"
        case "$line" in ''|'#'*) continue ;; esac
        line="${line#export }"
        key="${line%%=*}"
        value="${line#*=}"
        [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
        if [[ "$value" =~ ^\"(.*)\"$ ]] || [[ "$value" =~ ^\'(.*)\'$ ]]; then
            value="${BASH_REMATCH[1]}"
        fi
        [ -z "${!key+x}" ] && export "$key=$value"
    done < "$PROJECT_ROOT/.env"
fi

# Bound each studio's run so a hung scrape or AI call can't block future refreshes
if command -v timeout >/dev/null 2>&1; then
    TIMEOUT_CMD="timeout 45m"
else
    TIMEOUT_CMD=""
fi

# Workshop extraction runs through Claude Code (signed in with the Claude account on this machine)
export PATH="$HOME/.local/bin:$PATH"
if ! command -v claude >/dev/null 2>&1; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] ERROR: Claude Code CLI (claude) not found - install it and sign in" | tee -a "$LOG_FILE"
    exit 1
fi

# Function to log messages with timestamp
log_message() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

# Function to run command with error handling
run_command() {
    local cmd="$1"
    local description="$2"
    
    log_message "Starting: $description"
    log_message "Command: $cmd"
    
    if eval "$cmd" >> "$LOG_FILE" 2>&1; then
        log_message "SUCCESS: $description completed"
        return 0
    else
        log_message "ERROR: $description failed with exit code $?"
        return 1
    fi
}

# Start refresh process
log_message "=== Workshop Refresh Process Started ==="
log_message "Project Root: $PROJECT_ROOT"
log_message "Log File: $LOG_FILE"

# Initialize error counter
ERROR_COUNT=0

# Set Python interpreter to use virtual environment
PYTHON_CMD="$PROJECT_ROOT/venv/bin/python"

# Verify python interpreter exists
if [ ! -f "$PYTHON_CMD" ]; then
    log_message "ERROR: Python interpreter not found at $PYTHON_CMD"
    log_message "Please ensure virtual environment is set up correctly"
    exit 1
fi

log_message "Using Python interpreter: $PYTHON_CMD"

# Run workshop population scripts sequentially
# Run each command directly so output is visible in the console (and still logged)
$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio manifest --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: Manifest by TMN studio workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: Manifest by TMN studio workshop population completed"
fi

$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio vins --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: Vins studio workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: Vins studio workshop population completed"
fi

$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio dna --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: DNA studio workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: DNA studio workshop population completed"
fi

$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio danceinn --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: Dance Inn studio workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: Dance Inn studio workshop population completed"
fi

$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio rtribe --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: RTribe studio workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: RTribe studio workshop population completed"
fi

$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio goodmove --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: Good Move studio workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: Good Move studio workshop population completed"
fi

# Mumbai studios
$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio tangerine --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: Tangerine Arts Studio workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: Tangerine Arts Studio workshop population completed"
fi

$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio tarang --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: Tarang Studio workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: Tarang Studio workshop population completed"
fi

# Delhi NCR studios
$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio ysdc --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: YellowStripe (YSDC) workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: YellowStripe (YSDC) workshop population completed"
fi

$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio malang --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: Malang Dance Company workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: Malang Dance Company workshop population completed"
fi

$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio tenftdown --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: 10 Ft. Down Studios workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: 10 Ft. Down Studios workshop population completed"
fi

$TIMEOUT_CMD $PYTHON_CMD scripts/populate_workshops.py --env prod --studio peach --ai_model claude 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: Peach Dance Studio workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: Peach Dance Studio workshop population completed"
fi

$TIMEOUT_CMD $PYTHON_CMD scripts/manual_populate_workshops.py 2>&1 | tee -a "$LOG_FILE"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    log_message "ERROR: Manual workshop population failed"
    ((ERROR_COUNT++))
else
    log_message "SUCCESS: Manual workshop population completed"
fi

# Summary
log_message "=== Workshop Refresh Process Completed ==="
log_message "Total errors: $ERROR_COUNT"

if [ $ERROR_COUNT -eq 0 ]; then
    log_message "All workshop refresh operations completed successfully!"
    exit 0
else
    log_message "Workshop refresh completed with $ERROR_COUNT errors. Check log for details."
    exit 1
fi
