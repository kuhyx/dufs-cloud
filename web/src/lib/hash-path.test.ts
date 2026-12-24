import { createHashPath, readHash } from "./hash-path.ts";

const fireHashChange = (): void => {
  window.dispatchEvent(new HashChangeEvent("hashchange"));
};

describe("hash path", () => {
  beforeEach(() => {
    window.location.hash = "";
  });

  it("reads an empty hash as the root and normalizes others", () => {
    expect(readHash()).toBe("/");
    window.location.hash = "#/x/y/";
    expect(readHash()).toBe("/x/y");
  });

  it("reflects and updates the hash", () => {
    const hashPath = createHashPath();
    const listener = vi.fn();
    hashPath.subscribe(listener);
    expect(hashPath.getState()).toBe("/");
    hashPath.navigate("/x/y");
    fireHashChange();
    expect(hashPath.getState()).toBe("/x/y");
    expect(listener).toHaveBeenCalledOnce();
    hashPath.dispose();
  });

  it("keeps spaces, accents, # and % in a folder's name", () => {
    const hashPath = createHashPath();
    for (const path of ["/Google Drive", "/Cały weekend", "/a#b", "/100%25"]) {
      hashPath.navigate(path);
      fireHashChange();
      expect(hashPath.getState()).toBe(path);
    }
    hashPath.dispose();
  });

  it("reads a hand-typed address that is no valid encoding as it stands", () => {
    window.location.hash = "#/100%";
    expect(readHash()).toBe("/100%");
  });

  it("ignores hash changes after dispose", () => {
    const hashPath = createHashPath();
    hashPath.dispose();
    hashPath.navigate("/later");
    fireHashChange();
    expect(hashPath.getState()).toBe("/");
  });
});
