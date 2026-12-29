import type { Metadata } from "next";
import { THEME_BOOT, DEFAULT_THEME } from "../lib/theme";
import "./tokens.css";
import "./globals.css";

export const metadata: Metadata = {
  title: "Asher AI",
  description: "Private, on-device AI — one model, nothing leaves this Mac",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" data-theme={DEFAULT_THEME} data-effects="full">
      <head>
        {/* Applies the saved theme before first paint, so there is no flash. */}
        <script dangerouslySetInnerHTML={{ __html: THEME_BOOT }} />
      </head>
      <body>{children}</body>
    </html>
  );
}
