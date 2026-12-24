/** Google Docs in the mounted Drive folder: rclone shows each one as a small
 * `<name>.link.html` page that leads to the Doc. */

export function isDriveLink(name: string): boolean {
  return name.toLowerCase().endsWith(".link.html");
}

/** The Google address a link page leads to, or null when it leads elsewhere:
 * the page itself is never opened, so a planted one cannot run as the user. */
export function driveLinkTarget(html: string): string | null {
  const href = new DOMParser().parseFromString(html, "text/html").querySelector("a")?.getAttribute("href");
  const url = URL.parse(href ?? "");
  return url?.protocol === "https:" && url.hostname.endsWith(".google.com") ? url.href : null;
}
