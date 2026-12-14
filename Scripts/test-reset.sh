#!/bin/bash
# Reset local development state without touching the installed release or its permissions.
set -e

killall "TextWarden Dev" 2>/dev/null || true
sleep 1
defaults delete io.textwarden.TextWarden.Dev 2>/dev/null || true
rm -rf "$HOME/Library/Application Support/TextWarden Dev"
echo "TextWarden Dev reset. Run make run to test onboarding."
