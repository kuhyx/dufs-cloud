// The vmThreads test pool has no ReadableStream global, so a test imports it
// from node:stream/web at runtime. Without @types/node the module is unknown to
// tsc; type it as the DOM ReadableStream the rest of the web code already uses.
declare module "node:stream/web" {
  export const ReadableStream: typeof globalThis.ReadableStream;
}
