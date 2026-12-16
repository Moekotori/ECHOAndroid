// Runs in the pinned ECHOAndroid Rhino sandbox, never in the audio callback.
var preferences = {};
function onSettings(values) { preferences = values; }
function onLoad() { echo.log("Custom dashboard loaded"); }
function onPageOpen() { render(); }
function onAction(id) { if (id === "refresh") render(); }
function render() {
  var now = echo.playback.now();
  var title = now.ok ? (now.title || "Nothing playing") : "Allow playback.read first";
  echo.ui.setPage({
    title: "Custom dashboard",
    items: [
      { type: "text", text: preferences.heading || "Your listening space" },
      { type: "text", text: title },
      { type: "button", id: "refresh", label: "Refresh" }
    ]
  });
}
