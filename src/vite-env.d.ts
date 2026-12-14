/// <reference types="vite/client" />

// Cho TypeScript biết các import tài nguyên của Vite (png / svg / woff2 v.v.)
declare module "*.png" {
  const src: string;
  export default src;
}
declare module "*.jpg" {
  const src: string;
  export default src;
}
declare module "*.svg" {
  const src: string;
  export default src;
}
