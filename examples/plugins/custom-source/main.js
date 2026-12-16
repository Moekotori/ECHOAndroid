var settings = {};

function onSettings(values) {
  settings = values;
}

function tracks() {
  var line = (settings.openingLine || "").trim();
  return [
    {
      providerTrackId: "direct-audio",
      title: (settings.title || "").trim(),
      url: (settings.url || "").trim(),
      artworkUrl: (settings.artwork || "").trim(),
      lrc: line ? "[00:00.00]" + line : null
    },
    {
      providerTrackId: "direct-audio-2",
      title: (settings.secondTitle || "").trim(),
      url: (settings.secondUrl || "").trim()
    }
  ].filter(function (track) { return track.title && track.url; });
}

function onSourceSearch(request) {
  var query = request.query.toLowerCase();
  if (request.page !== 1) return { tracks: [] };
  return { tracks: tracks().filter(function (track) {
    return track.title.toLowerCase().indexOf(query) !== -1;
  }).map(function (track) {
    return { providerTrackId: track.providerTrackId, title: track.title };
  }) };
}

function onSourceBrowse(request) {
  if (request.page !== 1) return { tracks: [] };
  if (request.collectionId === null && tracks().length) {
    return { collections: [{ id: "links", kind: "folder", title: "我的直链" }] };
  }
  if (request.collectionId === "links") return onSourceSearch({ query: "", page: 1 });
  return { tracks: [] };
}

function onSourceResolve(request) {
  var entries = tracks();
  for (var index = 0; index < entries.length; index++) {
    if (entries[index].providerTrackId === request.providerTrackId) return entries[index];
  }
  return null;
}
