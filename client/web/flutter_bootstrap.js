{{flutter_js}}
{{flutter_build_config}}

// Without this the engine fetches Roboto and its fallback fonts (emoji, letters
// Vazirmatn lacks) from fonts.gstatic.com. web/fonts/ holds them, see docs/web.md.
_flutter.loader.load({
  config: { fontFallbackBaseUrl: new URL('fonts/', document.baseURI).href },
});
