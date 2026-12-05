// universal.js — wbudowany skrypt ArivaStore (iOS 16–26+ / RPPairing + Lockdown)
function activate(ctx, arivaDebug) {
  arivaDebug.log("Start universal.js dla " + ctx.appName + " (" + ctx.bundleID + ")");
  arivaDebug.log("Tryb: " + (ctx.target === "ariva" ? "Kontener Ariva" : "iPhone (Sideload)"));

  var tunnel = arivaDebug.connectTunnel(ctx.deviceIP, ctx.rpPort);
  if (tunnel && tunnel.error) {
    arivaDebug.log("Uwaga tunelu: " + tunnel.error);
  } else if (tunnel) {
    arivaDebug.log("Kanał gotowy: " + (tunnel.transport || "RSD") + " (" + (tunnel.service || "debugproxy") + ")");
  }

  var proc = arivaDebug.attachDebugger(ctx.bundleID, ctx.target, ctx.onLaunch);
  if (proc && proc.pid) {
    arivaDebug.log("Debugger Ariva podpięty (PID " + proc.pid + ")");
  }

  var flags = arivaDebug.enableJITFlags(ctx.bundleID);
  arivaDebug.log("Flagi JIT ustawione: " + (flags || "CS_DEBUGGED"));

  arivaDebug.detachKeepJIT(ctx.bundleID);
  arivaDebug.log("Debugger odłączony — JIT aktywny.");
  return { ok: true };
}
