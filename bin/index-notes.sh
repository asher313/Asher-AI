#!/bin/zsh
# index-notes.sh — make a folder of notes searchable by the AI.
#
#   index-notes.sh ~/Documents/Notes            index, or bring up to date
#   index-notes.sh --rebuild ~/Documents/Notes  forget EVERYTHING indexed first
#
# Re-run it whenever notes change: edited notes are replaced and deleted ones
# are forgotten. Reads .md .markdown .txt .text .org .rst.
exec "$HOME/ai-lab/.venv/bin/python" "${0:A:h}/index_notes.py" "$@"
