if .payload.type == "task_complete" then "final" elif .payload.type == "function_call" or .payload.type == "custom_tool_call" then "run" else "step" end
