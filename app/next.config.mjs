/** @type {import('next').NextConfig} */
const nextConfig = {
  // pdf-parse (pdfjs) must load from node_modules at runtime — bundling it
  // breaks its worker resolution ("Cannot find module pdf.worker.mjs").
  serverExternalPackages: ["pdf-parse", "mammoth"],
};

export default nextConfig;
