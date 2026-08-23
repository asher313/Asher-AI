import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "Asher Local AI",
  description: "Private AI running entirely on your Mac",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
