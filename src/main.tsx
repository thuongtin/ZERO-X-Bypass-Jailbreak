import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

// Giao diện do theme Astryx và ./ui.css tạo thành.
import { App } from "./App";

const root = document.getElementById("root");
if (root) {
  createRoot(root).render(
    <StrictMode>
      <App />
    </StrictMode>,
  );
}
