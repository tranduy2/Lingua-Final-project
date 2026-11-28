export function getSiteUrl(requestOrigin?: string) {
  const envUrl = process.env.NEXT_PUBLIC_SITE_URL?.trim();
  if (envUrl) {
    return envUrl.replace(/\/$/, "");
  }

  if (typeof window !== "undefined" && window.location?.origin) {
    return window.location.origin;
  }

  if (process.env.VERCEL_URL) {
    return `https://${process.env.VERCEL_URL}`.replace(/\/$/, "");
  }

  if (requestOrigin) {
    return requestOrigin.replace(/\/$/, "");
  }

  return "http://localhost:3000";
}

export function buildAuthRedirectUrl(nextPath = "/learn", requestOrigin?: string) {
  const baseUrl = getSiteUrl(requestOrigin);
  return `${baseUrl}/auth/callback?next=${encodeURIComponent(nextPath)}`;
}
