#!/usr/bin/env bash
# Runs only on the trusted planner runner. Provider settings live in qa.yml.
set -euo pipefail

generate() {
  local model=$1
  # Log only fixed failure descriptions and trusted validator diagnostics. CLI
  # stderr and jq errors may contain provider/PR data.
  if ! claude -p --model "$model" --output-format json --json-schema "$(cat schema.json)" \
    --tools '' --setting-sources '' --strict-mcp-config --mcp-config '{"mcpServers":{}}' \
    --permission-mode dontAsk --no-session-persistence < prompt.txt > result.json 2>/dev/null; then
    echo "QA planner failed: provider CLI returned an error" >&2
    return 1
  fi
  if ! jq -e --slurpfile gaps prompt.gaps.json '
    select(type == "object" and .is_error != true) | .structured_output
    | select(type == "object" and (.unverified | type == "array"))
    | .unverified += $gaps[0]' result.json > plan.json 2>/dev/null; then
    echo "QA planner failed: missing or malformed structured output" >&2
    return 1
  fi
  python3 "$GITHUB_WORKSPACE/tool/qa/qa.py" validate plan.json && log_effective_models
}

# Claude CLI's result metadata identifies the actual models used, including
# when the selected alias resolves differently after a CLI upgrade.
log_effective_models() {
  local models
  models=$(jq -r '(.modelUsage // {} | if type == "object" then keys[] else empty end)
    | select(test("^[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}$"))' result.json 2>/dev/null) || models=''
  if [ -n "$models" ]; then
    printf 'QA planner effective model(s): %s\n' "$models"
  else
    echo "QA planner effective model not reported by CLI"
  fi
}

# Scope credentials to each subprocess; neither provider receives the other's key.
generate_with_claude() (
  unset ZAI_API_KEY ANTHROPIC_API_KEY ANTHROPIC_BASE_URL
  echo "QA planner: Anthropic / $CLAUDE_MODEL"
  generate "$CLAUDE_MODEL"
)

generate_with_zai() (
  unset CLAUDE_CODE_OAUTH_TOKEN
  export ANTHROPIC_BASE_URL="$ZAI_BASE_URL"
  export ANTHROPIC_API_KEY="$ZAI_API_KEY"
  unset ZAI_API_KEY
  echo "QA planner: z.ai / $ZAI_MODEL"
  generate "$ZAI_MODEL"
)

if [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ] && generate_with_claude; then
  cp plan.json "$RUNNER_TEMP/qa-output/plan.json"
elif [ -n "${ZAI_API_KEY:-}" ] && generate_with_zai; then
  cp plan.json "$RUNNER_TEMP/qa-output/plan.json"
else
  printf '%s\n' '{"tests":[],"unverified":["QA planner unavailable"]}' > "$RUNNER_TEMP/qa-output/plan.json"
fi
