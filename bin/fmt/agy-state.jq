if .status == "RUNNING" then "run" elif .type == "PLANNER_RESPONSE" and ((.tool_calls // []) | length) == 0 then "final" else "step" end
