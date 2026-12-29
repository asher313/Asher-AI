import { NextRequest, NextResponse } from "next/server";
import { rejectReason } from "@/lib/requestGuard";

export function middleware(req: NextRequest) {
  const reason = rejectReason(req.method, req.headers, process.env.ASHER_ALLOWED_HOSTS);
  return reason ? NextResponse.json({ error: reason }, { status: 403 }) : NextResponse.next();
}

export const config = { matcher: "/api/:path*" };
