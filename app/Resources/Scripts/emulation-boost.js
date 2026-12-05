// emulation-boost.js — profil dla emulatorów (DolphiniOS, UTM, PojavLauncher)
function activate(ctx, arivaDebug) {
  arivaDebug.log("Start emulation-boost.js dla " + ctx.appName);
  arivaDebug.connectTunnel(ctx.deviceIP, ctx.rpPort);
  arivaDebug.attachDebugger(ctx.bundleID, ctx.target, ctx.onLaunch);
  var flags = arivaDebug.enableJITFlags(ctx.bundleID);
  arivaDebug.log("Dynarec W^X + JIT: " + (flags || "CS_DEBUGGED"));
  arivaDebug.detachKeepJIT(ctx.bundleID);
  return { ok: true };
}
