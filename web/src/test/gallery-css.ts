// The gallery's whole stylesheet as one string, for tests that scan the CSS.
// index.css only @imports the files in styles/, so the rules live there; they
// are joined in name order (their order inside index.css does not matter to a
// text scan).
const files = import.meta.glob<string>("../styles/*.css", {
  query: "?raw",
  import: "default",
  eager: true,
});

export const galleryCss = Object.values(files).join("\n");
