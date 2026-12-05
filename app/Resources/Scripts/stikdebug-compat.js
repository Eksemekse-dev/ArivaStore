// stikdebug-compat.js — profil RPPairing iOS 17.4–26.4+
function activate(ctx, arivaDebug) {
  arivaDebug.log("Inicjalizacja stikdebug-compat.js dla " + ctx.bundleID);
  var tunnel = arivaDebug.connectTunnel(ctx.deviceIP, ctx.rpPort);
  if (tunnel && tunnel.transport) {
    arivaDebug.log("Sesja RPPairing: " + tunnel.transport);
  }
  arivaDebug.attachDebugger(ctx.bundleID, "rp-pairing-dvt", true);
  var flags = arivaDebug.enableJITFlags(ctx.bundleID);
  arivaDebug.log("Status CS_DEBUGGED: " + (flags || "aktywny"));
  arivaDebug.detachKeepJIT(ctx.bundleID);
  return { ok: true };
}
