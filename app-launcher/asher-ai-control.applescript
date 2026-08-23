-- Asher AI — Local Stack Control Panel
-- Start / Restart / Stop the local AI, and open the chat window.
-- Calls the single-source scripts in ~/ai-lab/bin. Native dialogs, no deps.

property appTitle : "Asher AI"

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
	do shell script my binCmd("start-all.sh") & " >/dev/null 2>&1 &"
	try
		do shell script "for i in $(seq 1 60); do curl -s -o /dev/null -m 1 http://127.0.0.1:3200 && break; sleep 1; done"
	end try
	if (do shell script "[ -d '/Applications/Google Chrome.app' ] && echo yes || echo no") is "yes" then
		do shell script "open -na 'Google Chrome' --args --app=http://localhost:3200"
	else
		do shell script "open http://localhost:3200"
	end if
end openChat

on resultPanel(msg)
	set statusText to my oneLine()
	set fullMsg to msg & linefeed & linefeed & "Status:  " & statusText
	set r to button returned of (display dialog fullMsg buttons {"Quit", "Back", "Open Chat"} default button "Open Chat" with title appTitle with icon note)
	if r is "Open Chat" then
		my openChat()
		return "quit"
	else if r is "Quit" then
		return "quit"
	else
		return "back"
	end if
end resultPanel

on confirmAction(actionName, detail)
	try
		display dialog detail buttons {"Cancel", actionName} default button "Cancel" with title appTitle with icon caution
		return true
	on error number -128
		return false
	end try
end confirmAction

repeat
	set statusText to my oneLine()
	set hubMsg to "Control your local AI." & linefeed & linefeed & "Status:  " & statusText
	try
		set choice to button returned of (display dialog hubMsg buttons {"Stop", "Restart", "Start"} default button "Start" with title appTitle with icon note)
	on error number -128
		exit repeat
	end try

	if choice is "Start" then
		display notification "Loading models, gateway and app…" with title appTitle
		do shell script my binCmd("start-all.sh")
		if my resultPanel("Asher AI is up.") is "quit" then exit repeat

	else if choice is "Restart" then
		if my confirmAction("Restart", "This restarts everything. The AI goes offline for about a minute. Continue?") then
			display notification "Restarting…" with title appTitle
			do shell script my binCmd("restart-all.sh")
			if my resultPanel("Restarted.") is "quit" then exit repeat
		end if

	else if choice is "Stop" then
		if my confirmAction("Stop", "This shuts the AI down and frees its memory. The chat window will stop working until you start it again. Continue?") then
			display notification "Shutting down…" with title appTitle
			do shell script my binCmd("stop-all.sh")
			if my resultPanel("Stopped. Memory freed.") is "quit" then exit repeat
		end if
	end if
end repeat
