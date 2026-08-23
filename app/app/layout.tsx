import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "Asher Local AI",
  description: "Private, on-box AI — Mac Studio M4 Max",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
