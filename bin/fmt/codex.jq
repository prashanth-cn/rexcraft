def flat($n): tostring | gsub("[\\p{Cntrl}\\s]+"; " ") | ltrimstr(" ") | rtrimstr(" ") | .[0:$n];
fromjson? | select(type == "object") | (.payload | if type == "object" then . else {} end) as $p |
[ if .type == "response_item" then
    if $p.type == "message" and $p.role == "assistant" then
      ([$p.content[]? | objects | .text? // empty] | join(" ") | flat(200) | select(. != ""))
    elif $p.type == "function_call" or $p.type == "custom_tool_call" then
      "→ \($p.name // "" | flat(40)) \(($p.arguments // $p.input // "") | tostring | split("\n")[0] | flat(120))" | rtrimstr(" ")
    elif $p.type == "function_call_output" or $p.type == "custom_tool_call_output" then "✓"
    else empty end
  elif .type == "event_msg" then
    if $p.type == "item_completed" and ($p.item | type) == "object" and $p.item.type == "CommandExecution" then
      "  $ \(($p.item.command // "") | if type == "array" then (last // "") else . end | flat(120))"
    else empty end
  else empty end
] | select(length > 0) | join("  ")
