-- Asher AI — the local inference system (v3, 2026-09-05)
--
--   Launch this app  →  model + gateway + UI + knowledge start, the chat window opens.
--   Quit this app    →  everything stops and ~18 GB of memory is freed.
--   Nothing in the stack runs while this app is not running (all LaunchAgents are
--   RunAtLoad=false with no KeepAlive; this app is the only on/off switch).
--
-- Stay-open applet: `on run` starts, `on idle` watches health, `on reopen` (Dock click)
-- shows the panel, `on quit` stops. Scripts are single-source in ~/ai-lab/bin.

property appTitle : "Asher AI"
property chatURL : "http://localhost:3200"
property healthEvery : 60 -- seconds between health checks
property lastStatus : ""

on binCmd(n)
	return "$HOME/ai-lab/bin/" & n
end binCmd

on oneLine()
	try
		return do shell script my binCmd("stack-oneline.sh")
	on error
		return "status unavailable"
	end try
end oneLine

on openChat()
	try
		do shell script "for i in $(seq 1 30); do curl -s -o /dev/null -m 1 " & chatURL & " && break; sleep 1; done"
	end try
	if (do shell script "[ -d '/Applications/Google Chrome.app' ] && echo yes || echo no") is "yes" then
		do shell script "open -na 'Google Chrome' --args --app=" & chatURL
	else
		do shell script "open " & chatURL
	end if
end openChat

on startStack()
	display notification "Loading Qwen3.8-27B (~16 GB) — about a minute…" with title appTitle
	try
		do shell script my binCmd("start-all.sh")
		set lastStatus to my oneLine()
		display notification "Online · " & lastStatus with title appTitle
		return true
	on error errMsg
		display dialog "Asher AI could not start." & linefeed & linefeed & errMsg buttons {"Quit"} default button "Quit" with title appTitle with icon stop
		return false
	end try
end startStack

on run
	if my startStack() then
		my openChat()
	else
		quit
	end if
end run

on reopen
	set statusText to my oneLine()
	set msg to "Qwen3.8-27B Heretic-ARA · 100% on this Mac · 127.0.0.1 only" & linefeed & linefeed & "Status:  " & statusText & linefeed & linefeed & "Quit Asher AI (⌘Q) to stop the model and free ~18 GB."
	try
		set r to button returned of (display dialog msg buttons {"Restart", "Details", "Open Chat"} default button "Open Chat" with title appTitle with icon note)
	on error number -128
		return
	end try
	if r is "Open Chat" then
		my openChat()
	else if r is "Restart" then
		display notification "Restarting…" with title appTitle
		try
			do shell script my binCmd("restart-all.sh")
			display notification "Online · " & my oneLine() with title appTitle
		on error errMsg
			display dialog "Restart failed." & linefeed & linefeed & errMsg buttons {"OK"} default button "OK" with title appTitle with icon stop
		end try
	else if r is "Details" then
		try
			set details to do shell script my binCmd("status.sh")
		on error errMsg
			set details to errMsg
		end try
		display dialog details buttons {"OK"} default button "OK" with title appTitle with icon note
	end if
end reopen

on idle
	-- health watchdog: say something only when the state changes
	set s to my oneLine()
	if s is not lastStatus then
		if s contains "model ○" then
			display notification "The model stopped answering — click the Dock icon → Restart, or see ~/Library/Logs/ai/model.err.log" with title appTitle
		else if lastStatus contains "model ○" then
			display notification "Model back online · " & s with title appTitle
		end if
		set lastStatus to s
	end if
	return healthEvery
end idle

on quit
	display notification "Stopping the model and freeing memory…" with title appTitle
	try
		do shell script my binCmd("stop-all.sh")
	end try
	continue quit
end quit
