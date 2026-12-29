import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "Asher AI",
  description: "Private, on-device AI — one model, nothing leaves this Mac",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
