/* Omarchy chrome for T3 Code (user override).
   Keeps the composer border and focus ring tightly attached to the actual
   prompt input card ([data-chat-composer-main-surface]) instead of stretching
   around attached banners such as Usage limits. */

:root, .dark {
  /* The fontconfig alias `omarchy font set` writes. Naming it twice keeps
     Chromium from shrinking a lone `monospace` to its 13px default. */
  --font-sans: monospace, monospace;
  --font-mono: monospace, monospace;
  --default-font-family: var(--font-sans);
  --radius: var(--omarchy-radius);
}
html, body { font-family: var(--font-sans) !important; }

/* One radius for every framed surface, as the shell draws them. */
[data-slot="composer-host"],
[data-chat-composer-main-surface],
[data-slot="menu-popup"],
[data-slot="popover-popup"],
[data-slot="dialog-popup"],
[data-slot="tooltip-popup"],
[data-slot="button"],
[data-slot="input"],
[data-slot="select-trigger"],
[data-thread-item],
[data-thread-details-card],
[data-user-message-bubble],
.chat-markdown-codeblock {
  border-radius: var(--omarchy-radius) !important;
}

/* Menus and dialogs: flat, framed in the foreground. */
[data-slot="menu-popup"],
[data-slot="popover-popup"],
[data-slot="dialog-popup"] {
  background: {{ background }} !important;
  border: 2px solid {{ foreground }} !important;
  box-shadow: none !important;
}
[data-slot="tooltip-popup"] {
  background: {{ mix background foreground 4% }} !important;
  color: {{ foreground }} !important;
  border: 1px solid {{ mix background foreground 40% }} !important;
  box-shadow: none !important;
}

/* Controls: the shell's normal border, the accent while focused. */
[data-slot="input"],
[data-slot="select-trigger"] {
  border-color: {{ mix background foreground 40% }} !important;
  box-shadow: none !important;
}
[data-slot="input"]:focus-within,
[data-slot="select-trigger"]:focus-visible {
  border-color: {{ accent }} !important;
}

/* Keep the composer frame and focus ring on the prompt input surface itself,
   never expanding to wrap attached banners (e.g. Usage limits) above it. */
[data-slot="composer-shell"]:has([data-chat-composer-main-surface])::before,
[data-slot="composer-host"]:has([data-chat-composer-main-surface])::before,
[data-slot="composer-host"]:has([data-chat-composer-main-surface])::after {
  display: none !important;
}
[data-slot="composer-host"]:has([data-chat-composer-main-surface]) {
  background: transparent !important;
  border: 0 !important;
  box-shadow: none !important;
}
[data-slot="composer-host"]:has([data-chat-composer-main-surface]):focus-within {
  border-color: transparent !important;
  box-shadow: none !important;
}

[data-chat-composer-main-surface] {
  background: {{ background }} !important;
  border: 1px solid {{ mix background foreground 40% }} !important;
  box-shadow: none !important;
}
[data-chat-composer-main-surface]::after {
  display: none !important;
}
[data-chat-composer-main-surface]:focus-within {
  border-color: {{ accent }} !important;
  box-shadow: inset 0 0 0 1px {{ accent }} !important;
}

/* Fallback if composer-host is ever rendered without main-surface. */
[data-slot="composer-host"]:not(:has([data-chat-composer-main-surface])) {
  background: {{ background }} !important;
  border: 1px solid {{ mix background foreground 40% }} !important;
  box-shadow: none !important;
}
[data-slot="composer-host"]:not(:has([data-chat-composer-main-surface])):focus-within {
  border-color: {{ accent }} !important;
  box-shadow: inset 0 0 0 1px {{ accent }} !important;
}

/* Segmented groups: separate framed buttons, as the shell's button group. */
[data-slot="toggle-group"][data-variant="segmented"] {
  background: transparent !important;
  border: 0 !important;
  box-shadow: none !important;
  padding: 0 !important;
  gap: 6px !important;
}
[data-slot="toggle-group"][data-variant="segmented"] [data-slot="separator"] {
  display: none !important;
}
[data-slot="toggle-group"][data-variant="segmented"] [data-slot="toggle"] {
  background: {{ mix background foreground 4% }} !important;
  color: {{ foreground }} !important;
  border: 1px solid {{ mix background foreground 40% }} !important;
  border-radius: var(--omarchy-radius) !important;
  box-shadow: none !important;
}
[data-slot="toggle-group"][data-variant="segmented"] [data-slot="toggle"]::before {
  box-shadow: none !important;
}
[data-slot="toggle-group"][data-variant="segmented"] [data-slot="toggle"]:hover:not([data-pressed]) {
  background: {{ mix background foreground 8% }} !important;
  border-color: {{ mix background foreground 25% }} !important;
}
[data-slot="toggle-group"][data-variant="segmented"] [data-slot="toggle"][data-pressed] {
  background: {{ mix background foreground 18% }} !important;
  border-color: {{ mix background foreground 18% }} !important;
  font-weight: 700;
}

[data-user-message-bubble] {
  border: 1px solid {{ mix background foreground 25% }} !important;
}
.chat-markdown-codeblock,
[data-thread-details-card] {
  border: 1px solid {{ mix background foreground 12% }} !important;
  box-shadow: none !important;
}

::-webkit-scrollbar { width: 8px; height: 8px; }
::-webkit-scrollbar-track { background: transparent; }
::-webkit-scrollbar-thumb { background: {{ muted }}; border-radius: var(--omarchy-radius); }
::-webkit-scrollbar-thumb:hover { background: {{ dark_foreground }}; }
[data-slot="scroll-area-thumb"] { background: {{ muted }} !important; }

::selection { background: {{ selection }}; color: {{ bright_foreground }}; }
