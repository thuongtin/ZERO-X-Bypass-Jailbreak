import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// Renderer process dùng base tương đối: sau khi đóng gói, Electron nạp dist/index.html qua file://.
export default defineConfig({
  base: "./",
  plugins: [react()],
  build: {
    outDir: "dist",
    emptyOutDir: true,
    assetsInlineLimit: 0,
  },
  server: {
    port: 5273,
    strictPort: true,
  },
});
