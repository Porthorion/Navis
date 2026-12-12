// Navis Cast Web Receiver logic. Hosted next to index.html on R2 (see
// tool/publish_cast_receiver.sh); the page stays dumb: the phone resolves the
// now-playing title/art and pushes it, the receiver only applies it.
// Protocol (namespace urn:x-cast:com.porthorion.navis, JSON):
//   {v:1, type:'NOW_PLAYING', contentId, title, artist, imageUrl}
// Unknown v/type/fields are ignored, so older pages keep working.

// Returns the updated MediaInformation, or null when the message must be ignored.
function applyNowPlaying(mediaInfo, msg) {
  if (!mediaInfo || !msg || typeof msg !== 'object') return null;
  if (msg.v !== 1 || msg.type !== 'NOW_PLAYING') return null;
  if (typeof msg.contentId !== 'string' || msg.contentId !== mediaInfo.contentId) return null;
  const metadata = mediaInfo.metadata || (mediaInfo.metadata = {});
  if (typeof msg.title === 'string') metadata.title = msg.title;
  if (typeof msg.artist === 'string') metadata.artist = msg.artist;
  if (typeof msg.imageUrl === 'string' && /^https?:\/\//.test(msg.imageUrl)) metadata.images = [{ url: msg.imageUrl }];
  return mediaInfo;
}

if (typeof module !== 'undefined') module.exports = { applyNowPlaying };

if (typeof cast !== 'undefined') {
  const context = cast.framework.CastReceiverContext.getInstance();
  const playerManager = context.getPlayerManager();
  // Declared before start() (CAF requirement), so the namespace is listed in
  // RECEIVER_STATUS, which the sender uses as readiness.
  const options = new cast.framework.CastReceiverOptions();
  options.customNamespaces = {
    'urn:x-cast:com.porthorion.navis': cast.framework.system.MessageType.JSON,
  };
  try {
    context.addCustomMessageListener('urn:x-cast:com.porthorion.navis', (event) => {
      const mediaInfo = applyNowPlaying(playerManager.getMediaInformation(), event.data);
      // true = broadcast MEDIA_STATUS so every sender sees the new title too.
      if (mediaInfo) playerManager.setMediaInformation(mediaInfo, true);
    });
  } catch (e) {
    // Never block start(): without it the TV shows nothing and the phone waits.
    console.error('Navis namespace listener failed', e);
  }
  context.start(options);
}
