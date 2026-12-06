def flat($n): tostring | gsub("[\\p{Cntrl}\\s]+"; " ") | ltrimstr(" ") | rtrimstr(" ") | .[0:$n];
def arg: (.arguments // {}) | (if type == "object" then (to_entries | .[0].value // "") else . end) | if type == "string" then . else tojson end | split("\n")[0] | flat(120);
fromjson? | select(type == "object") | (.message // {}) as $m |
[ if .type == "message" then
    if $m.role == "assistant" then
      (($m.content // [])[] | if .type == "text" then (.text // "" | flat(200) | select(. != ""))
        elif .type == "toolCall" then "→ \(.name // "" | flat(40)) \(arg)" | rtrimstr(" ")
        else empty end)
    elif $m.role == "toolResult" then (if $m.isError == true then "✗" else "✓" end)
    else empty end
  elif .type == "custom" and .customType == "session_exit" then "── done ──"
  else empty end
] | select(length > 0) | join("  ")
