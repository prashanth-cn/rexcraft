def flat($n): tostring | gsub("[\\p{Cntrl}\\s]+"; " ") | ltrimstr(" ") | rtrimstr(" ") | .[0:$n];
def vis: tostring | gsub("<system-reminder>[\\s\\S]*?(</system-reminder>|$)"; "") | gsub("<SYSTEM_MESSAGE>[\\s\\S]*?(</SYSTEM_MESSAGE>|$)"; "");
def arg: (.args // {}) | (if type == "object" then (to_entries | .[0].value // "") else . end) | if type == "string" then . else tojson end | flat(120);
fromjson? | select(type == "object") |
[ if .type == "PLANNER_RESPONSE" then
    ((.content // "") | vis | flat(200) | select(. != "")),
    ((.tool_calls // [] | if type == "array" then . else [] end)[] | objects | "→ \(.name // "" | flat(40)) \(arg)" | rtrimstr(" "))
  elif .type == "GENERIC" then
    (if .status == "DONE" then "✓" elif .status == "RUNNING" then empty else "✗" end)
  else empty end
] | select(length > 0) | join("  ")
