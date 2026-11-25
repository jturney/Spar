/** Entry point of the Spar renderer bundle. */
export { startSpar, type StartOptions } from "./host.ts";
export { type DesktopOptions, splitFrames, startDesktop } from "./desktop.ts";
export { decodeFrame, type DecodedFrame } from "./decode.ts";
export {
  type ApplyErrorCode,
  type DecodeErrorCode,
  type ErrorCode,
  FrameHeader,
  type Op,
  ProtocolError,
  type Value,
} from "./protocol.ts";
export { SparElement } from "./plugin.ts";
export { PluginRegistry, pluginTag } from "./registry.ts";
export { Renderer, type RendererOptions } from "./renderer.ts";
