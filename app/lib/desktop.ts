/**
 * The bridge to the desktop app (desktop/main.swift). In an ordinary browser
 * there is no bridge and these do nothing.
 */

type Bridge = { postMessage(message: { copy: string } | { command: "restart" } | { busy: boolean }): void };

function bridge(): Bridge | undefined {
  if (typeof window === "undefined") return undefined;
  return (window as { webkit?: { messageHandlers?: { asher?: Bridge } } }).webkit?.messageHandlers?.asher;
}

export const inDesktopApp = () => bridge() !== undefined;

export const restartServices = () => bridge()?.postMessage({ command: "restart" });

/** Makes the eye in the Dock icon pulse while a reply is being worked on. */
export const reportBusy = (busy: boolean) => bridge()?.postMessage({ busy });

/** A web view may withhold navigator.clipboard, so the app does the copying there. */
export async function copyText(text: string): Promise<void> {
  const b = bridge();
  if (b) b.postMessage({ copy: text });
  else await navigator.clipboard.writeText(text);
}
