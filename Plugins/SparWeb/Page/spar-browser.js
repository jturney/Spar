// vendor/javascriptkit/runtime.js
var SwiftClosureDeallocator = class {
  constructor(exports$1) {
    if (typeof FinalizationRegistry === "undefined") {
      throw new Error("The Swift part of JavaScriptKit was configured to require the availability of JavaScript WeakRefs. Please build with `-Xswiftc -DJAVASCRIPTKIT_WITHOUT_WEAKREFS` to disable features that use WeakRefs.");
    }
    this.functionRegistry = new FinalizationRegistry((id) => {
      exports$1.swjs_free_host_function(id);
    });
  }
  track(func, func_ref) {
    this.functionRegistry.register(func, func_ref);
  }
};
function assertNever(x, message) {
  throw new Error(message);
}
var MAIN_THREAD_TID = -1;
var decode = (kind, payload1, payload2, objectSpace) => {
  switch (kind) {
    case 0:
      switch (payload1) {
        case 0:
          return false;
        case 1:
          return true;
      }
    // falls through
    case 2:
      return payload2;
    case 1:
    case 3:
    case 7:
    case 8:
      return objectSpace.getObject(payload1);
    case 4:
      return null;
    case 5:
      return void 0;
    default:
      assertNever(kind, `JSValue Type kind "${kind}" is not supported`);
  }
};
var decodeArray = (ptr, length, memory, objectSpace) => {
  const basePtr = ptr >>> 0;
  const count = length >>> 0;
  if (count === 0) {
    return [];
  }
  let result = [];
  for (let index = 0; index < count; index++) {
    const base = basePtr + 16 * index;
    const kind = memory.getUint32(base, true);
    const payload1 = memory.getUint32(base + 4, true);
    const payload2 = memory.getFloat64(base + 8, true);
    result.push(decode(kind, payload1, payload2, objectSpace));
  }
  return result;
};
var write = (value, kind_ptr, payload1_ptr, payload2_ptr, is_exception, memory, objectSpace) => {
  const kind = writeAndReturnKindBits(value, payload1_ptr, payload2_ptr, is_exception, memory, objectSpace);
  memory.setUint32(kind_ptr >>> 0, kind, true);
};
var writeAndReturnKindBits = (value, payload1_ptr, payload2_ptr, is_exception, memory, objectSpace) => {
  const exceptionBit = (is_exception ? 1 : 0) << 31;
  const payload1Offset = payload1_ptr >>> 0;
  const payload2Offset = payload2_ptr >>> 0;
  if (value === null) {
    return exceptionBit | 4;
  }
  const writeRef = (kind) => {
    memory.setUint32(payload1Offset, objectSpace.retain(value), true);
    return exceptionBit | kind;
  };
  const type = typeof value;
  switch (type) {
    case "boolean": {
      memory.setUint32(payload1Offset, value ? 1 : 0, true);
      return exceptionBit | 0;
    }
    case "number": {
      memory.setFloat64(payload2Offset, value, true);
      return exceptionBit | 2;
    }
    case "string": {
      return writeRef(
        1
        /* Kind.String */
      );
    }
    case "undefined": {
      return exceptionBit | 5;
    }
    case "object": {
      return writeRef(
        3
        /* Kind.Object */
      );
    }
    case "function": {
      return writeRef(
        3
        /* Kind.Object */
      );
    }
    case "symbol": {
      return writeRef(
        7
        /* Kind.Symbol */
      );
    }
    case "bigint": {
      return writeRef(
        8
        /* Kind.BigInt */
      );
    }
    default:
      assertNever(type, `Type "${type}" is not supported yet`);
  }
  throw new Error("Unreachable");
};
function decodeObjectRefs(ptr, length, memory) {
  const basePtr = ptr >>> 0;
  const count = length >>> 0;
  const result = new Array(count);
  for (let i = 0; i < count; i++) {
    result[i] = memory.getUint32(basePtr + 4 * i, true);
  }
  return result;
}
var ITCInterface = class {
  constructor(memory) {
    this.memory = memory;
  }
  send(sendingObject, transferringObjects, sendingContext) {
    const object = this.memory.getObject(sendingObject);
    const transfer = transferringObjects.map((ref) => this.memory.getObject(ref));
    return { object, sendingContext, transfer };
  }
  sendObjects(sendingObjects, transferringObjects, sendingContext) {
    const objects = sendingObjects.map((ref) => this.memory.getObject(ref));
    const transfer = transferringObjects.map((ref) => this.memory.getObject(ref));
    return { object: objects, sendingContext, transfer };
  }
  invokeRemoteJSObjectBody(invocationContext) {
    return { object: void 0, transfer: [] };
  }
  release(objectRef) {
    this.memory.release(objectRef);
    return { object: void 0, transfer: [] };
  }
};
var MessageBroker = class {
  constructor(selfTid, threadChannel, handlers) {
    this.selfTid = selfTid;
    this.threadChannel = threadChannel;
    this.handlers = handlers;
  }
  request(message) {
    if (message.data.targetTid == this.selfTid) {
      this.handlers.onRequest(message);
    } else if ("postMessageToWorkerThread" in this.threadChannel) {
      this.threadChannel.postMessageToWorkerThread(message.data.targetTid, message, []);
    } else if ("postMessageToMainThread" in this.threadChannel) {
      this.threadChannel.postMessageToMainThread(message, []);
    } else {
      throw new Error("unreachable");
    }
  }
  reply(message) {
    if (message.data.sourceTid == this.selfTid) {
      this.handlers.onResponse(message);
      return;
    }
    const transfer = message.data.response.ok ? message.data.response.value.transfer : [];
    if ("postMessageToWorkerThread" in this.threadChannel) {
      this.threadChannel.postMessageToWorkerThread(message.data.sourceTid, message, transfer);
    } else if ("postMessageToMainThread" in this.threadChannel) {
      this.threadChannel.postMessageToMainThread(message, transfer);
    } else {
      throw new Error("unreachable");
    }
  }
  onReceivingRequest(message) {
    if (message.data.targetTid == this.selfTid) {
      this.handlers.onRequest(message);
    } else if ("postMessageToWorkerThread" in this.threadChannel) {
      this.threadChannel.postMessageToWorkerThread(message.data.targetTid, message, []);
    } else if ("postMessageToMainThread" in this.threadChannel) {
      throw new Error("unreachable");
    }
  }
  onReceivingResponse(message) {
    if (message.data.sourceTid == this.selfTid) {
      this.handlers.onResponse(message);
    } else if ("postMessageToWorkerThread" in this.threadChannel) {
      const transfer = message.data.response.ok ? message.data.response.value.transfer : [];
      this.threadChannel.postMessageToWorkerThread(message.data.sourceTid, message, transfer);
    } else if ("postMessageToMainThread" in this.threadChannel) {
      throw new Error("unreachable");
    }
  }
};
function serializeError(error) {
  if (error instanceof Error) {
    return {
      isError: true,
      value: {
        message: error.message,
        name: error.name,
        stack: error.stack
      }
    };
  }
  return { isError: false, value: error };
}
function deserializeError(error) {
  if (error.isError) {
    return Object.assign(new Error(error.value.message), error.value);
  }
  return error.value;
}
var globalVariable = globalThis;
var SLOT_BITS = 24;
var SLOT_MASK = (1 << SLOT_BITS) - 1;
var GEN_MASK = (1 << 32 - SLOT_BITS) - 1;
var JSObjectSpace = class {
  constructor() {
    this._slotByValue = /* @__PURE__ */ new Map();
    this._values = [];
    this._stateBySlot = [];
    this._freeSlotStack = [];
    this._values[0] = void 0;
    this._values[1] = globalVariable;
    this._slotByValue.set(globalVariable, 1);
    this._stateBySlot[1] = 1;
  }
  retain(value) {
    const slot = this._slotByValue.get(value);
    if (slot !== void 0) {
      const state2 = this._stateBySlot[slot];
      const nextState = state2 + 1 >>> 0;
      if ((nextState & SLOT_MASK) === 0) {
        throw new RangeError(`Reference count overflow at slot ${slot}`);
      }
      this._stateBySlot[slot] = nextState;
      return (nextState & ~SLOT_MASK | slot) >>> 0;
    }
    let newSlot;
    let state;
    if (this._freeSlotStack.length > 0) {
      newSlot = this._freeSlotStack.pop();
      const gen = this._stateBySlot[newSlot] >>> SLOT_BITS;
      state = (gen << SLOT_BITS | 1) >>> 0;
    } else {
      newSlot = this._values.length;
      if (newSlot > SLOT_MASK) {
        throw new RangeError(`Reference slot overflow: ${newSlot} exceeds ${SLOT_MASK}`);
      }
      state = 1;
    }
    this._stateBySlot[newSlot] = state;
    this._values[newSlot] = value;
    this._slotByValue.set(value, newSlot);
    return (state & ~SLOT_MASK | newSlot) >>> 0;
  }
  retainByRef(reference) {
    const state = this._getValidatedSlotState(reference);
    const slot = reference & SLOT_MASK;
    const nextState = state + 1 >>> 0;
    if ((nextState & SLOT_MASK) === 0) {
      throw new RangeError(`Reference count overflow at slot ${slot}`);
    }
    this._stateBySlot[slot] = nextState;
    return reference;
  }
  release(reference) {
    const state = this._getValidatedSlotState(reference);
    const slot = reference & SLOT_MASK;
    if ((state & SLOT_MASK) > 1) {
      this._stateBySlot[slot] = state - 1 >>> 0;
      return;
    }
    this._slotByValue.delete(this._values[slot]);
    this._values[slot] = void 0;
    const nextGen = (state >>> SLOT_BITS) + 1 & GEN_MASK;
    this._stateBySlot[slot] = nextGen << SLOT_BITS >>> 0;
    this._freeSlotStack.push(slot);
  }
  getObject(reference) {
    this._getValidatedSlotState(reference);
    return this._values[reference & SLOT_MASK];
  }
  // Returns the packed state for the slot, after validating the reference.
  _getValidatedSlotState(reference) {
    const slot = reference & SLOT_MASK;
    if (slot === 0)
      throw new ReferenceError(`Attempted to use invalid reference ${reference}`);
    const state = this._stateBySlot[slot];
    if (state === void 0 || (state & SLOT_MASK) === 0) {
      throw new ReferenceError(`Attempted to use invalid reference ${reference}`);
    }
    if (state >>> SLOT_BITS !== reference >>> SLOT_BITS) {
      throw new ReferenceError(`Attempted to use stale reference ${reference}`);
    }
    return state;
  }
};
var SwiftRuntime = class {
  constructor(options) {
    this.version = 708;
    this.textDecoder = new TextDecoder("utf-8");
    this.textEncoder = new TextEncoder();
    this.UnsafeEventLoopYield = UnsafeEventLoopYield;
    this.importObjects = () => this.wasmImports;
    this._instance = null;
    this.memory = new JSObjectSpace();
    this._closureDeallocator = null;
    this.tid = null;
    this.options = options || {};
    this.getDataView = () => {
      throw new Error("Please call setInstance() before using any JavaScriptKit APIs from Swift.");
    };
    this.getUint8Array = () => {
      throw new Error("Please call setInstance() before using any JavaScriptKit APIs from Swift.");
    };
    this.wasmMemory = null;
  }
  setInstance(instance) {
    this._instance = instance;
    const wasmMemory = instance.exports.memory;
    if (wasmMemory instanceof WebAssembly.Memory) {
      let cachedDataView = new DataView(wasmMemory.buffer);
      let cachedUint8Array = new Uint8Array(wasmMemory.buffer);
      if (Object.getPrototypeOf(wasmMemory.buffer).constructor.name === "SharedArrayBuffer") {
        this.getDataView = () => {
          if (cachedDataView.buffer !== wasmMemory.buffer) {
            cachedDataView = new DataView(wasmMemory.buffer);
          }
          return cachedDataView;
        };
        this.getUint8Array = () => {
          if (cachedUint8Array.buffer !== wasmMemory.buffer) {
            cachedUint8Array = new Uint8Array(wasmMemory.buffer);
          }
          return cachedUint8Array;
        };
      } else {
        this.getDataView = () => {
          if (cachedDataView.buffer.byteLength === 0) {
            cachedDataView = new DataView(wasmMemory.buffer);
          }
          return cachedDataView;
        };
        this.getUint8Array = () => {
          if (cachedUint8Array.byteLength === 0) {
            cachedUint8Array = new Uint8Array(wasmMemory.buffer);
          }
          return cachedUint8Array;
        };
      }
      this.wasmMemory = wasmMemory;
    } else {
      throw new Error("instance.exports.memory is not a WebAssembly.Memory!?");
    }
    if (typeof this.exports._start === "function") {
      throw new Error(`JavaScriptKit supports only WASI reactor ABI.
                Please make sure you are building with:
                -Xswiftc -Xclang-linker -Xswiftc -mexec-model=reactor
                `);
    }
    if (this.exports.swjs_library_version() != this.version) {
      throw new Error(`The versions of JavaScriptKit are incompatible.
                WebAssembly runtime ${this.exports.swjs_library_version()} != JS runtime ${this.version}`);
    }
  }
  main() {
    const instance = this.instance;
    try {
      if (typeof instance.exports.main === "function") {
        instance.exports.main();
      } else if (typeof instance.exports.__main_argc_argv === "function") {
        instance.exports.__main_argc_argv(0, 0);
      }
    } catch (error) {
      if (error instanceof UnsafeEventLoopYield) {
        return;
      }
      throw error;
    }
  }
  /**
   * Start a new thread with the given `tid` and `startArg`, which
   * is forwarded to the `wasi_thread_start` function.
   * This function is expected to be called from the spawned Web Worker thread.
   */
  startThread(tid, startArg) {
    this.tid = tid;
    const instance = this.instance;
    try {
      if (typeof instance.exports.wasi_thread_start === "function") {
        instance.exports.wasi_thread_start(tid, startArg);
      } else {
        throw new Error(`The WebAssembly module is not built for wasm32-unknown-wasip1-threads target.`);
      }
    } catch (error) {
      if (error instanceof UnsafeEventLoopYield) {
        return;
      }
      throw error;
    }
  }
  get instance() {
    if (!this._instance)
      throw new Error("WebAssembly instance is not set yet");
    return this._instance;
  }
  get exports() {
    return this.instance.exports;
  }
  get closureDeallocator() {
    if (this._closureDeallocator)
      return this._closureDeallocator;
    const features = this.exports.swjs_library_features();
    const librarySupportsWeakRef = (features & 1) != 0;
    if (librarySupportsWeakRef) {
      this._closureDeallocator = new SwiftClosureDeallocator(this.exports);
    }
    return this._closureDeallocator;
  }
  callHostFunction(host_func_id, line, file, args) {
    const argc = args.length;
    const argv = this.exports.swjs_prepare_host_function_call(argc);
    const memory = this.memory;
    const dataView = this.getDataView();
    for (let index = 0; index < args.length; index++) {
      const argument = args[index];
      const base = argv + 16 * index;
      write(argument, base, base + 4, base + 8, false, dataView, memory);
    }
    let output;
    const callback_func_ref = memory.retain((result) => {
      output = result;
    });
    const alreadyReleased = this.exports.swjs_call_host_function(host_func_id, argv, argc, callback_func_ref);
    if (alreadyReleased) {
      throw new Error(`The JSClosure has been already released by Swift side. The closure is created at ${file}:${line} @${host_func_id}`);
    }
    this.exports.swjs_cleanup_host_function_call(argv);
    return output;
  }
  get wasmImports() {
    let broker = null;
    const getMessageBroker = (threadChannel) => {
      var _a;
      if (broker)
        return broker;
      const itcInterface = new ITCInterface(this.memory);
      const defaultRequestHandler = (message) => {
        const request = message.data.request;
        const result = itcInterface[request.method].apply(itcInterface, request.parameters);
        return { ok: true, value: result };
      };
      const requestHandlers = {
        invokeRemoteJSObjectBody: (message) => {
          const invocationContext = message.data.request.parameters[0];
          const hasError = this.exports.swjs_invoke_remote_jsobject_body(invocationContext);
          return {
            ok: true,
            value: {
              object: hasError,
              sendingContext: message.data.context,
              transfer: []
            }
          };
        }
      };
      const defaultResponseHandler = (message) => {
        if (message.data.response.ok) {
          const object = this.memory.retain(message.data.response.value.object);
          this.exports.swjs_receive_response(object, message.data.context);
        } else {
          const error = deserializeError(message.data.response.error);
          const errorObject = this.memory.retain(error);
          this.exports.swjs_receive_error(errorObject, message.data.context);
        }
      };
      const responseHandlers = {
        invokeRemoteJSObjectBody: (_message) => {
        }
      };
      const newBroker = new MessageBroker((_a = this.tid) !== null && _a !== void 0 ? _a : -1, threadChannel, {
        onRequest: (message) => {
          var _a2;
          let returnValue;
          try {
            const method = message.data.request.method;
            const handler = (_a2 = requestHandlers[method]) !== null && _a2 !== void 0 ? _a2 : defaultRequestHandler;
            returnValue = handler(message);
          } catch (error) {
            returnValue = {
              ok: false,
              error: serializeError(error)
            };
          }
          const responseMessage = {
            type: "response",
            data: {
              sourceTid: message.data.sourceTid,
              context: message.data.context,
              requestMethod: message.data.request.method,
              response: returnValue
            }
          };
          try {
            newBroker.reply(responseMessage);
          } catch (error) {
            responseMessage.data.response = {
              ok: false,
              error: serializeError(new TypeError(`Failed to serialize message: ${error}`))
            };
            newBroker.reply(responseMessage);
          }
        },
        onResponse: (message) => {
          var _a2;
          const method = message.data.requestMethod;
          const handler = (_a2 = responseHandlers[method]) !== null && _a2 !== void 0 ? _a2 : defaultResponseHandler;
          handler(message);
        }
      });
      broker = newBroker;
      return newBroker;
    };
    return {
      swjs_set_prop: (ref, name, kind, payload1, payload2) => {
        const memory = this.memory;
        const obj = memory.getObject(ref);
        const key = memory.getObject(name);
        const value = decode(kind, payload1, payload2, memory);
        obj[key] = value;
      },
      swjs_get_prop: (ref, name, payload1_ptr, payload2_ptr) => {
        const memory = this.memory;
        const obj = memory.getObject(ref);
        const key = memory.getObject(name);
        const result = obj[key];
        return writeAndReturnKindBits(result, payload1_ptr, payload2_ptr, false, this.getDataView(), this.memory);
      },
      swjs_set_subscript: (ref, index, kind, payload1, payload2) => {
        const memory = this.memory;
        const obj = memory.getObject(ref);
        const value = decode(kind, payload1, payload2, memory);
        obj[index] = value;
      },
      swjs_get_subscript: (ref, index, payload1_ptr, payload2_ptr) => {
        const obj = this.memory.getObject(ref);
        const result = obj[index];
        return writeAndReturnKindBits(result, payload1_ptr, payload2_ptr, false, this.getDataView(), this.memory);
      },
      swjs_encode_string: (ref, bytes_ptr_result) => {
        const memory = this.memory;
        const bytes = this.textEncoder.encode(memory.getObject(ref));
        const bytes_ptr = memory.retain(bytes);
        this.getDataView().setUint32(bytes_ptr_result >>> 0, bytes_ptr, true);
        return bytes.length;
      },
      swjs_decode_string: (
        // NOTE: TextDecoder can't decode typed arrays backed by SharedArrayBuffer
        this.options.sharedMemory == true ? (bytes_ptr, length) => {
          const bytesOffset = bytes_ptr >>> 0;
          const byteLength = length >>> 0;
          const bytes = this.getUint8Array().slice(bytesOffset, bytesOffset + byteLength);
          const string = this.textDecoder.decode(bytes);
          return this.memory.retain(string);
        } : (bytes_ptr, length) => {
          const bytesOffset = bytes_ptr >>> 0;
          const byteLength = length >>> 0;
          const bytes = this.getUint8Array().subarray(bytesOffset, bytesOffset + byteLength);
          const string = this.textDecoder.decode(bytes);
          return this.memory.retain(string);
        }
      ),
      swjs_load_string: (ref, buffer) => {
        const bytes = this.memory.getObject(ref);
        this.getUint8Array().set(bytes, buffer >>> 0);
      },
      swjs_call_function: (ref, argv, argc, payload1_ptr, payload2_ptr) => {
        const memory = this.memory;
        const func = memory.getObject(ref);
        let result;
        try {
          const args = decodeArray(argv, argc, this.getDataView(), memory);
          result = func(...args);
        } catch (error) {
          return writeAndReturnKindBits(error, payload1_ptr, payload2_ptr, true, this.getDataView(), this.memory);
        }
        return writeAndReturnKindBits(result, payload1_ptr, payload2_ptr, false, this.getDataView(), this.memory);
      },
      swjs_call_function_no_catch: (ref, argv, argc, payload1_ptr, payload2_ptr) => {
        const memory = this.memory;
        const func = memory.getObject(ref);
        const args = decodeArray(argv, argc, this.getDataView(), memory);
        const result = func(...args);
        return writeAndReturnKindBits(result, payload1_ptr, payload2_ptr, false, this.getDataView(), this.memory);
      },
      swjs_call_function_with_this: (obj_ref, func_ref, argv, argc, payload1_ptr, payload2_ptr) => {
        const memory = this.memory;
        const obj = memory.getObject(obj_ref);
        const func = memory.getObject(func_ref);
        let result;
        try {
          const args = decodeArray(argv, argc, this.getDataView(), memory);
          result = func.apply(obj, args);
        } catch (error) {
          return writeAndReturnKindBits(error, payload1_ptr, payload2_ptr, true, this.getDataView(), this.memory);
        }
        return writeAndReturnKindBits(result, payload1_ptr, payload2_ptr, false, this.getDataView(), this.memory);
      },
      swjs_call_function_with_this_no_catch: (obj_ref, func_ref, argv, argc, payload1_ptr, payload2_ptr) => {
        const memory = this.memory;
        const obj = memory.getObject(obj_ref);
        const func = memory.getObject(func_ref);
        const args = decodeArray(argv, argc, this.getDataView(), memory);
        const result = func.apply(obj, args);
        return writeAndReturnKindBits(result, payload1_ptr, payload2_ptr, false, this.getDataView(), this.memory);
      },
      swjs_call_new: (ref, argv, argc) => {
        const memory = this.memory;
        const constructor = memory.getObject(ref);
        const args = decodeArray(argv, argc, this.getDataView(), memory);
        const instance = new constructor(...args);
        return this.memory.retain(instance);
      },
      swjs_call_throwing_new: (ref, argv, argc, exception_kind_ptr, exception_payload1_ptr, exception_payload2_ptr) => {
        let memory = this.memory;
        const constructor = memory.getObject(ref);
        let result;
        try {
          const args = decodeArray(argv, argc, this.getDataView(), memory);
          result = new constructor(...args);
        } catch (error) {
          write(error, exception_kind_ptr, exception_payload1_ptr, exception_payload2_ptr, true, this.getDataView(), this.memory);
          return -1;
        }
        memory = this.memory;
        write(null, exception_kind_ptr, exception_payload1_ptr, exception_payload2_ptr, false, this.getDataView(), memory);
        return memory.retain(result);
      },
      swjs_instanceof: (obj_ref, constructor_ref) => {
        const memory = this.memory;
        const obj = memory.getObject(obj_ref);
        const constructor = memory.getObject(constructor_ref);
        return obj instanceof constructor;
      },
      swjs_value_equals: (lhs_ref, rhs_ref) => {
        const memory = this.memory;
        const lhs = memory.getObject(lhs_ref);
        const rhs = memory.getObject(rhs_ref);
        return lhs == rhs;
      },
      swjs_create_function: (host_func_id, line, file) => {
        var _a;
        const fileString = this.memory.getObject(file);
        const func = (...args) => this.callHostFunction(host_func_id, line, fileString, args);
        const func_ref = this.memory.retain(func);
        (_a = this.closureDeallocator) === null || _a === void 0 ? void 0 : _a.track(func, host_func_id);
        return func_ref;
      },
      swjs_create_oneshot_function: (host_func_id, line, file) => {
        const fileString = this.memory.getObject(file);
        const func = (...args) => this.callHostFunction(host_func_id, line, fileString, args);
        const func_ref = this.memory.retain(func);
        return func_ref;
      },
      swjs_create_typed_array: (constructor_ref, elementsPtr, length) => {
        const ArrayType = this.memory.getObject(constructor_ref);
        if (length == 0) {
          return this.memory.retain(new ArrayType());
        }
        const array = new ArrayType(this.wasmMemory.buffer, elementsPtr >>> 0, length >>> 0);
        return this.memory.retain(array.slice());
      },
      swjs_create_object: () => {
        return this.memory.retain({});
      },
      swjs_load_typed_array: (ref, buffer) => {
        const memory = this.memory;
        const typedArray = memory.getObject(ref);
        const bytes = new Uint8Array(typedArray.buffer);
        this.getUint8Array().set(bytes, buffer >>> 0);
      },
      swjs_release: (ref) => {
        this.memory.release(ref);
      },
      swjs_release_remote: (tid, ref) => {
        var _a;
        if (!this.options.threadChannel) {
          throw new Error("threadChannel is not set in options given to SwiftRuntime. Please set it to release objects on remote threads.");
        }
        const broker2 = getMessageBroker(this.options.threadChannel);
        broker2.request({
          type: "request",
          data: {
            sourceTid: (_a = this.tid) !== null && _a !== void 0 ? _a : MAIN_THREAD_TID,
            targetTid: tid,
            context: 0,
            request: {
              method: "release",
              parameters: [ref]
            }
          }
        });
      },
      swjs_i64_to_bigint: (value, signed) => {
        return this.memory.retain(signed ? value : BigInt.asUintN(64, value));
      },
      swjs_bigint_to_i64: (ref, signed) => {
        const object = this.memory.getObject(ref);
        if (typeof object !== "bigint") {
          throw new Error(`Expected a BigInt, but got ${typeof object}`);
        }
        if (signed) {
          return object;
        } else {
          if (object < BigInt(0)) {
            return BigInt(0);
          }
          return BigInt.asIntN(64, object);
        }
      },
      swjs_i64_to_bigint_slow: (lower, upper, signed) => {
        const value = BigInt.asUintN(32, BigInt(lower)) + (BigInt.asUintN(32, BigInt(upper)) << BigInt(32));
        return this.memory.retain(signed ? BigInt.asIntN(64, value) : BigInt.asUintN(64, value));
      },
      swjs_unsafe_event_loop_yield: () => {
        throw new UnsafeEventLoopYield();
      },
      swjs_send_job_to_main_thread: (unowned_job) => {
        this.postMessageToMainThread({
          type: "job",
          data: unowned_job
        });
      },
      swjs_listen_message_from_main_thread: () => {
        const threadChannel = this.options.threadChannel;
        if (!(threadChannel && "listenMessageFromMainThread" in threadChannel)) {
          throw new Error("listenMessageFromMainThread is not set in options given to SwiftRuntime. Please set it to listen to wake events from the main thread.");
        }
        const broker2 = getMessageBroker(threadChannel);
        threadChannel.listenMessageFromMainThread((message) => {
          switch (message.type) {
            case "wake":
              this.exports.swjs_wake_worker_thread();
              break;
            case "request": {
              broker2.onReceivingRequest(message);
              break;
            }
            case "response": {
              broker2.onReceivingResponse(message);
              break;
            }
            default: {
              const unknownMessage = message;
              throw new Error(`Unknown message type: ${unknownMessage}`);
            }
          }
        });
      },
      swjs_wake_up_worker_thread: (tid) => {
        this.postMessageToWorkerThread(tid, { type: "wake" });
      },
      swjs_listen_message_from_worker_thread: (tid) => {
        const threadChannel = this.options.threadChannel;
        if (!(threadChannel && "listenMessageFromWorkerThread" in threadChannel)) {
          throw new Error("listenMessageFromWorkerThread is not set in options given to SwiftRuntime. Please set it to listen to jobs from worker threads.");
        }
        const broker2 = getMessageBroker(threadChannel);
        threadChannel.listenMessageFromWorkerThread(tid, (message) => {
          switch (message.type) {
            case "job":
              this.exports.swjs_enqueue_main_job_from_worker(message.data);
              break;
            case "request": {
              broker2.onReceivingRequest(message);
              break;
            }
            case "response": {
              broker2.onReceivingResponse(message);
              break;
            }
            default: {
              const unknownMessage = message;
              throw new Error(`Unknown message type: ${unknownMessage}`);
            }
          }
        });
      },
      swjs_terminate_worker_thread: (tid) => {
        var _a;
        const threadChannel = this.options.threadChannel;
        if (threadChannel && "terminateWorkerThread" in threadChannel) {
          (_a = threadChannel.terminateWorkerThread) === null || _a === void 0 ? void 0 : _a.call(threadChannel, tid);
        }
      },
      swjs_get_worker_thread_id: () => {
        return this.tid || -1;
      },
      swjs_request_sending_object: (sending_object, transferring_objects, transferring_objects_count, object_source_tid, sending_context) => {
        var _a;
        if (!this.options.threadChannel) {
          throw new Error("threadChannel is not set in options given to SwiftRuntime. Please set it to request transferring objects.");
        }
        const broker2 = getMessageBroker(this.options.threadChannel);
        const transferringObjects = decodeObjectRefs(transferring_objects, transferring_objects_count, this.getDataView());
        broker2.request({
          type: "request",
          data: {
            sourceTid: (_a = this.tid) !== null && _a !== void 0 ? _a : MAIN_THREAD_TID,
            targetTid: object_source_tid,
            context: sending_context,
            request: {
              method: "send",
              parameters: [
                sending_object,
                transferringObjects,
                sending_context
              ]
            }
          }
        });
      },
      swjs_request_sending_objects: (sending_objects, sending_objects_count, transferring_objects, transferring_objects_count, object_source_tid, sending_context) => {
        var _a;
        if (!this.options.threadChannel) {
          throw new Error("threadChannel is not set in options given to SwiftRuntime. Please set it to request transferring objects.");
        }
        const broker2 = getMessageBroker(this.options.threadChannel);
        const dataView = this.getDataView();
        const sendingObjects = decodeObjectRefs(sending_objects, sending_objects_count, dataView);
        const transferringObjects = decodeObjectRefs(transferring_objects, transferring_objects_count, dataView);
        broker2.request({
          type: "request",
          data: {
            sourceTid: (_a = this.tid) !== null && _a !== void 0 ? _a : MAIN_THREAD_TID,
            targetTid: object_source_tid,
            context: sending_context,
            request: {
              method: "sendObjects",
              parameters: [
                sendingObjects,
                transferringObjects,
                sending_context
              ]
            }
          }
        });
      },
      swjs_request_remote_jsobject_body: (object_source_tid, invocation_context) => {
        var _a;
        if (!this.options.threadChannel) {
          throw new Error("threadChannel is not set in options given to SwiftRuntime. Please set it to request remote JSObject access.");
        }
        const broker2 = getMessageBroker(this.options.threadChannel);
        broker2.request({
          type: "request",
          data: {
            sourceTid: (_a = this.tid) !== null && _a !== void 0 ? _a : MAIN_THREAD_TID,
            targetTid: object_source_tid,
            context: invocation_context,
            request: {
              method: "invokeRemoteJSObjectBody",
              parameters: [invocation_context]
            }
          }
        });
      }
    };
  }
  postMessageToMainThread(message, transfer = []) {
    const threadChannel = this.options.threadChannel;
    if (!(threadChannel && "postMessageToMainThread" in threadChannel)) {
      throw new Error("postMessageToMainThread is not set in options given to SwiftRuntime. Please set it to send messages to the main thread.");
    }
    threadChannel.postMessageToMainThread(message, transfer);
  }
  postMessageToWorkerThread(tid, message, transfer = []) {
    const threadChannel = this.options.threadChannel;
    if (!(threadChannel && "postMessageToWorkerThread" in threadChannel)) {
      throw new Error("postMessageToWorkerThread is not set in options given to SwiftRuntime. Please set it to send messages to worker threads.");
    }
    threadChannel.postMessageToWorkerThread(tid, message, transfer);
  }
};
var UnsafeEventLoopYield = class extends Error {
};

// vendor/javascriptkit/instantiate.js
var MODULE_PATH = "app.wasm";
async function createInstantiator(options, swift) {
  return {
    /**
     * @param {WebAssembly.Imports} importObject
     * @param {unknown} importsContext
     */
    addImports: (importObject, importsContext) => {
      const unexpectedBjsCall = () => {
        throw new Error("Unexpected call to BridgeJS function");
      };
      importObject["bjs"] = {
        swift_js_return_string: unexpectedBjsCall,
        swift_js_init_memory: unexpectedBjsCall,
        swift_js_make_js_string: unexpectedBjsCall,
        swift_js_init_memory_with_result: unexpectedBjsCall,
        swift_js_throw: unexpectedBjsCall,
        swift_js_retain: unexpectedBjsCall,
        swift_js_release: unexpectedBjsCall,
        swift_js_push_i32: unexpectedBjsCall,
        swift_js_push_f32: unexpectedBjsCall,
        swift_js_push_f64: unexpectedBjsCall,
        swift_js_push_string: unexpectedBjsCall,
        swift_js_pop_i32: unexpectedBjsCall,
        swift_js_pop_f32: unexpectedBjsCall,
        swift_js_pop_f64: unexpectedBjsCall,
        swift_js_return_optional_bool: unexpectedBjsCall,
        swift_js_return_optional_int: unexpectedBjsCall,
        swift_js_return_optional_string: unexpectedBjsCall,
        swift_js_return_optional_double: unexpectedBjsCall,
        swift_js_return_optional_float: unexpectedBjsCall,
        swift_js_return_optional_heap_object: unexpectedBjsCall,
        swift_js_return_optional_object: unexpectedBjsCall,
        swift_js_get_optional_int_presence: unexpectedBjsCall,
        swift_js_get_optional_int_value: unexpectedBjsCall,
        swift_js_get_optional_string: unexpectedBjsCall,
        swift_js_get_optional_float_presence: unexpectedBjsCall,
        swift_js_get_optional_float_value: unexpectedBjsCall,
        swift_js_get_optional_double_presence: unexpectedBjsCall,
        swift_js_get_optional_double_value: unexpectedBjsCall,
        swift_js_get_optional_heap_object_pointer: unexpectedBjsCall,
        swift_js_push_pointer: unexpectedBjsCall,
        swift_js_pop_pointer: unexpectedBjsCall,
        swift_js_push_i64: unexpectedBjsCall,
        swift_js_pop_i64: unexpectedBjsCall,
        swift_js_closure_unregister: unexpectedBjsCall,
        swift_js_push_typed_array: unexpectedBjsCall,
        swift_js_make_promise: unexpectedBjsCall,
        bjs_core_register_type_handles: unexpectedBjsCall
      };
    },
    /** @param {WebAssembly.Instance} instance */
    setInstance: (instance) => {
    },
    /** @param {WebAssembly.Instance} instance */
    createExports: (instance) => {
      return {};
    }
  };
}
async function instantiate(options) {
  const { instantiator, ...result } = await _instantiate(options);
  options.wasi.initialize(result.instance);
  result.swift.main();
  return result;
}
async function _instantiate(options) {
  const _WebAssembly = options.WebAssembly || WebAssembly;
  const moduleSource = options.module;
  const { wasi } = options;
  const swift = new SwiftRuntime({});
  const instantiator = await createInstantiator(options, swift);
  const importObject = {
    javascript_kit: swift.wasmImports,
    wasi_snapshot_preview1: wasi.wasiImport
  };
  const importsContext = {
    getInstance: () => instance,
    getExports: () => exports,
    _swift: swift
  };
  instantiator.addImports(importObject, importsContext);
  options.addToCoreImports?.(importObject, importsContext);
  let module;
  let instance;
  let exports;
  if (moduleSource instanceof _WebAssembly.Module) {
    module = moduleSource;
    instance = await _WebAssembly.instantiate(module, importObject);
  } else if (typeof Response === "function" && (moduleSource instanceof Response || moduleSource instanceof Promise)) {
    if (typeof _WebAssembly.instantiateStreaming === "function") {
      const result = await _WebAssembly.instantiateStreaming(
        moduleSource,
        importObject
      );
      module = result.module;
      instance = result.instance;
    } else {
      const moduleBytes = await (await moduleSource).arrayBuffer();
      module = await _WebAssembly.compile(moduleBytes);
      instance = await _WebAssembly.instantiate(module, importObject);
    }
  } else {
    module = await _WebAssembly.compile(moduleSource);
    instance = await _WebAssembly.instantiate(module, importObject);
  }
  instance = options.instrumentInstance?.(instance, { _swift: swift }) ?? instance;
  swift.setInstance(instance);
  instantiator.setInstance(instance);
  exports = instantiator.createExports(instance);
  return {
    instance,
    swift,
    exports,
    instantiator
  };
}

// node_modules/uwasi/lib/esm/abi.js
var WASIAbi = class _WASIAbi {
  constructor() {
    this.encoder = new TextEncoder();
    this.decoder = new TextDecoder();
  }
  writeString(memory, value, offset) {
    const bytes = this.encoder.encode(value);
    const buffer = new Uint8Array(memory.buffer, offset, bytes.length);
    buffer.set(bytes);
    return bytes.length;
  }
  readString(memory, ptr, len) {
    const buffer = new Uint8Array(memory.buffer, ptr, len);
    return this.decoder.decode(buffer);
  }
  byteLength(value) {
    return this.encoder.encode(value).length;
  }
  iovViews(memory, iovs, iovsLen) {
    const iovsBuffers = [];
    let iovsOffset = iovs;
    for (let i = 0; i < iovsLen; i++) {
      const offset = memory.getUint32(iovsOffset + _WASIAbi.iovec_t.bufferOffset, true);
      const len = memory.getUint32(iovsOffset + _WASIAbi.iovec_t.lengthOffset, true);
      iovsBuffers.push(new Uint8Array(memory.buffer, offset, len));
      iovsOffset += _WASIAbi.iovec_t.size;
    }
    return iovsBuffers;
  }
  readSubscriptions(memory, ptr, count) {
    const subscriptions = [];
    const layout = _WASIAbi.subscription_t;
    for (let i = 0; i < count; i++) {
      const base = ptr + i * layout.size;
      const userdata = memory.getBigUint64(base + layout.userdataOffset, true);
      const tag = memory.getUint8(base + layout.tagOffset);
      switch (tag) {
        case _WASIAbi.WASI_EVENTTYPE_CLOCK:
          subscriptions.push({
            userdata,
            type: "clock",
            clockId: memory.getUint32(base + layout.clock.idOffset, true),
            timeout: memory.getBigUint64(base + layout.clock.timeoutOffset, true),
            precision: memory.getBigUint64(base + layout.clock.precisionOffset, true),
            flags: memory.getUint16(base + layout.clock.flagsOffset, true)
          });
          break;
        case _WASIAbi.WASI_EVENTTYPE_FD_READ:
        case _WASIAbi.WASI_EVENTTYPE_FD_WRITE:
          subscriptions.push({
            userdata,
            type: tag === _WASIAbi.WASI_EVENTTYPE_FD_READ ? "fd_read" : "fd_write",
            fd: memory.getUint32(base + layout.fdReadWrite.fdOffset, true)
          });
          break;
        default:
          subscriptions.push({ userdata, type: "unknown", tag });
          break;
      }
    }
    return subscriptions;
  }
  writeEvent(memory, ptr, event) {
    var _a;
    const layout = _WASIAbi.event_t;
    memory.setBigUint64(ptr + layout.userdataOffset, event.userdata, true);
    memory.setUint16(ptr + layout.errorOffset, event.error, true);
    memory.setUint8(ptr + layout.typeOffset, event.type);
    memory.setBigUint64(ptr + layout.fdReadWrite.nbytesOffset, (_a = event.nbytes) !== null && _a !== void 0 ? _a : BigInt(0), true);
    memory.setUint16(ptr + layout.fdReadWrite.flagsOffset, event.hangup ? 1 : 0, true);
  }
  writeFilestat(memory, ptr, filetype, stat = {}) {
    var _a, _b, _c, _d, _e, _f, _g;
    memory.setBigUint64(ptr, (_a = stat.dev) !== null && _a !== void 0 ? _a : BigInt(0), true);
    memory.setBigUint64(ptr + 8, (_b = stat.ino) !== null && _b !== void 0 ? _b : BigInt(0), true);
    memory.setUint8(ptr + 16, filetype);
    memory.setBigUint64(ptr + 24, (_c = stat.nlink) !== null && _c !== void 0 ? _c : BigInt(1), true);
    memory.setBigUint64(ptr + 32, (_d = stat.size) !== null && _d !== void 0 ? _d : BigInt(0), true);
    memory.setBigUint64(ptr + 40, (_e = stat.atim) !== null && _e !== void 0 ? _e : BigInt(0), true);
    memory.setBigUint64(ptr + 48, (_f = stat.mtim) !== null && _f !== void 0 ? _f : BigInt(0), true);
    memory.setBigUint64(ptr + 56, (_g = stat.ctim) !== null && _g !== void 0 ? _g : BigInt(0), true);
  }
  /**
   * Serialize one `dirent` followed by its name into `ptr`, truncating at
   * `bufferEnd`. Returns the number of bytes written (possibly partial, per
   * `fd_readdir` semantics).
   */
  writeDirent(memory, ptr, bufferEnd, entry) {
    const nameBytes = this.encoder.encode(entry.name);
    const record2 = new Uint8Array(24 + nameBytes.length);
    const view = new DataView(record2.buffer);
    view.setBigUint64(0, entry.nextCookie, true);
    view.setBigUint64(8, entry.ino, true);
    view.setUint32(16, nameBytes.length, true);
    view.setUint8(20, entry.type);
    record2.set(nameBytes, 24);
    const writable = Math.min(record2.length, bufferEnd - ptr);
    new Uint8Array(memory.buffer, ptr, writable).set(record2.subarray(0, writable));
    return writable;
  }
  writeFdstat(memory, ptr, filetype, flags) {
    memory.setUint8(ptr, filetype);
    memory.setUint16(ptr + 2, flags, true);
    memory.setBigUint64(
      ptr + 8,
      /* rights_base */
      BigInt(0),
      true
    );
    memory.setBigUint64(
      ptr + 16,
      /* rights_inheriting */
      BigInt(0),
      true
    );
  }
};
WASIAbi.WASI_ESUCCESS = 0;
WASIAbi.WASI_ERRNO_BADF = 8;
WASIAbi.WASI_ENOSYS = 52;
WASIAbi.WASI_ERRNO_NOTSUP = 58;
WASIAbi.WASI_CLOCK_REALTIME = 0;
WASIAbi.WASI_CLOCK_MONOTONIC = 1;
WASIAbi.WASI_CLOCK_PROCESS_CPUTIME_ID = 2;
WASIAbi.WASI_CLOCK_THREAD_CPUTIME_ID = 3;
WASIAbi.WASI_EVENTTYPE_CLOCK = 0;
WASIAbi.WASI_EVENTTYPE_FD_READ = 1;
WASIAbi.WASI_EVENTTYPE_FD_WRITE = 2;
WASIAbi.WASI_SUBCLOCKFLAGS_ABSTIME = 1;
WASIAbi.WASI_ERRNO_ACCES = 2;
WASIAbi.WASI_ERRNO_ISDIR = 31;
WASIAbi.WASI_ERRNO_INVAL = 28;
WASIAbi.WASI_ERRNO_FBIG = 22;
WASIAbi.WASI_ERRNO_NOSPC = 51;
WASIAbi.WASI_ERRNO_LOOP = 32;
WASIAbi.WASI_ERRNO_MLINK = 34;
WASIAbi.WASI_ERRNO_NAMETOOLONG = 37;
WASIAbi.WASI_ERRNO_NOTDIR = 54;
WASIAbi.WASI_ERRNO_NOTEMPTY = 55;
WASIAbi.WASI_ERRNO_NOENT = 44;
WASIAbi.WASI_ERRNO_EXIST = 20;
WASIAbi.WASI_ERRNO_IO = 29;
WASIAbi.WASI_ERRNO_PERM = 63;
WASIAbi.WASI_ERRNO_NOTSOCK = 57;
WASIAbi.WASI_ERRNO_SPIPE = 70;
WASIAbi.WASI_ERRNO_NOTCAPABLE = 76;
WASIAbi.WASI_FDFLAGS_APPEND = 1 << 0;
WASIAbi.WASI_FDFLAGS_DSYNC = 1 << 1;
WASIAbi.WASI_FDFLAGS_NONBLOCK = 1 << 2;
WASIAbi.WASI_FDFLAGS_RSYNC = 1 << 3;
WASIAbi.WASI_FDFLAGS_SYNC = 1 << 4;
WASIAbi.WASI_FSTFLAGS_ATIM = 1 << 0;
WASIAbi.WASI_FSTFLAGS_ATIM_NOW = 1 << 1;
WASIAbi.WASI_FSTFLAGS_MTIM = 1 << 2;
WASIAbi.WASI_FSTFLAGS_MTIM_NOW = 1 << 3;
WASIAbi.WASI_LOOKUPFLAGS_SYMLINK_FOLLOW = 1 << 0;
WASIAbi.WASI_WHENCE_SET = 0;
WASIAbi.WASI_WHENCE_CUR = 1;
WASIAbi.WASI_WHENCE_END = 2;
WASIAbi.WASI_FILETYPE_CHARACTER_DEVICE = 2;
WASIAbi.WASI_FILETYPE_DIRECTORY = 3;
WASIAbi.WASI_FILETYPE_REGULAR_FILE = 4;
WASIAbi.WASI_FILETYPE_SYMBOLIC_LINK = 7;
WASIAbi.WASI_OFLAGS_CREAT = 1 << 0;
WASIAbi.WASI_OFLAGS_DIRECTORY = 1 << 1;
WASIAbi.WASI_OFLAGS_EXCL = 1 << 2;
WASIAbi.WASI_OFLAGS_TRUNC = 1 << 3;
WASIAbi.IMPORT_FUNCTIONS = [
  "args_get",
  "args_sizes_get",
  "clock_res_get",
  "clock_time_get",
  "environ_get",
  "environ_sizes_get",
  "fd_advise",
  "fd_allocate",
  "fd_close",
  "fd_datasync",
  "fd_fdstat_get",
  "fd_fdstat_set_flags",
  "fd_fdstat_set_rights",
  "fd_filestat_get",
  "fd_filestat_set_size",
  "fd_filestat_set_times",
  "fd_pread",
  "fd_prestat_dir_name",
  "fd_prestat_get",
  "fd_pwrite",
  "fd_read",
  "fd_readdir",
  "fd_renumber",
  "fd_seek",
  "fd_sync",
  "fd_tell",
  "fd_write",
  "path_create_directory",
  "path_filestat_get",
  "path_filestat_set_times",
  "path_link",
  "path_open",
  "path_readlink",
  "path_remove_directory",
  "path_rename",
  "path_symlink",
  "path_unlink_file",
  "poll_oneoff",
  "proc_exit",
  "proc_raise",
  "random_get",
  "sched_yield",
  "sock_accept",
  "sock_recv",
  "sock_send",
  "sock_shutdown"
];
WASIAbi.iovec_t = {
  size: 8,
  bufferOffset: 0,
  lengthOffset: 4
};
WASIAbi.subscription_t = {
  size: 48,
  userdataOffset: 0,
  // union tag byte of subscription_u
  tagOffset: 8,
  // payload of the union, 8-byte aligned after the tag
  contentsOffset: 16,
  clock: {
    idOffset: 16,
    timeoutOffset: 24,
    precisionOffset: 32,
    flagsOffset: 40
  },
  fdReadWrite: {
    fdOffset: 16
  }
};
WASIAbi.event_t = {
  size: 32,
  userdataOffset: 0,
  errorOffset: 8,
  typeOffset: 10,
  fdReadWrite: {
    nbytesOffset: 16,
    flagsOffset: 24
  }
};
var WASIProcExit = class {
  constructor(code) {
    this.code = code;
  }
  /** @deprecated Use 'code' instead.
   *  Has been renamed to have loose compatibility
   *  with other implementations **/
  get exitCode() {
    return this.code;
  }
};

// node_modules/uwasi/lib/esm/features/args.js
function useArgs() {
  return (options, abi, memoryView) => {
    const args = options.args || [];
    return {
      args_get: (argv, argvBuf) => {
        let offsetOffset = argv;
        let bufferOffset = argvBuf;
        const view = memoryView();
        for (const arg of args) {
          view.setUint32(offsetOffset, bufferOffset, true);
          offsetOffset += 4;
          bufferOffset += abi.writeString(view, `${arg}\0`, bufferOffset);
        }
        return WASIAbi.WASI_ESUCCESS;
      },
      args_sizes_get: (argc, argvBufSize) => {
        const view = memoryView();
        view.setUint32(argc, args.length, true);
        const bufferSize = args.reduce((acc, arg) => acc + abi.byteLength(arg) + 1, 0);
        view.setUint32(argvBufSize, bufferSize, true);
        return WASIAbi.WASI_ESUCCESS;
      }
    };
  };
}

// node_modules/uwasi/lib/esm/features/clock.js
function useClock() {
  return (options, abi, memoryView) => {
    return {
      clock_res_get: (clockId, resolution) => {
        let resolutionValue;
        switch (clockId) {
          case WASIAbi.WASI_CLOCK_MONOTONIC:
          case WASIAbi.WASI_CLOCK_PROCESS_CPUTIME_ID:
          case WASIAbi.WASI_CLOCK_THREAD_CPUTIME_ID: {
            resolutionValue = 5e3;
            break;
          }
          case WASIAbi.WASI_CLOCK_REALTIME: {
            resolutionValue = 1e6;
            break;
          }
          default:
            return WASIAbi.WASI_ENOSYS;
        }
        const view = memoryView();
        view.setBigUint64(resolution, BigInt(resolutionValue), true);
        return WASIAbi.WASI_ESUCCESS;
      },
      clock_time_get: (clockId, precision, time) => {
        let nowMs = 0;
        switch (clockId) {
          // CPU-time clocks are approximated with the monotonic clock: JS
          // hosts expose no CPU-time source, and on a single-threaded host
          // uptime is the closest observable value. This mirrors wasi-libc's
          // own compatibility strategy after preview2 dropped these clocks
          // (https://github.com/WebAssembly/wasi-clocks).
          case WASIAbi.WASI_CLOCK_MONOTONIC:
          case WASIAbi.WASI_CLOCK_PROCESS_CPUTIME_ID:
          case WASIAbi.WASI_CLOCK_THREAD_CPUTIME_ID: {
            nowMs = performance.now();
            break;
          }
          case WASIAbi.WASI_CLOCK_REALTIME: {
            nowMs = Date.now();
            break;
          }
          default:
            return WASIAbi.WASI_ENOSYS;
        }
        const view = memoryView();
        if (BigInt) {
          const msToNs2 = (ms) => {
            const msInt = Math.trunc(ms);
            const decimal = BigInt(Math.round((ms - msInt) * 1e6));
            const ns = BigInt(msInt) * BigInt(1e6);
            return ns + decimal;
          };
          const now = BigInt(msToNs2(nowMs));
          view.setBigUint64(time, now, true);
        } else {
          const now = Date.now() * 1e6;
          view.setUint32(time, now & 65535, true);
          view.setUint32(time + 4, now & 4294901760, true);
        }
        return WASIAbi.WASI_ESUCCESS;
      }
    };
  };
}

// node_modules/uwasi/lib/esm/features/environ.js
function useEnviron() {
  return (options, abi, memoryView) => {
    return {
      environ_get: (environ, environBuf) => {
        let offsetOffset = environ;
        let bufferOffset = environBuf;
        const view = memoryView();
        for (const key in options.env) {
          const value = options.env[key];
          view.setUint32(offsetOffset, bufferOffset, true);
          offsetOffset += 4;
          bufferOffset += abi.writeString(view, `${key}=${value}\0`, bufferOffset);
        }
        return WASIAbi.WASI_ESUCCESS;
      },
      environ_sizes_get: (environ, environBufSize) => {
        const view = memoryView();
        view.setUint32(environ, Object.keys(options.env || {}).length, true);
        view.setUint32(environBufSize, Object.entries(options.env || {}).reduce((acc, [key, value]) => {
          return acc + abi.byteLength(key) + 1 + abi.byteLength(value) + 1;
        }, 0), true);
        return WASIAbi.WASI_ESUCCESS;
      }
    };
  };
}

// node_modules/uwasi/lib/esm/features/fd.js
var WritableTextProxy = class {
  constructor(handler, outputBuffers) {
    this.handler = handler;
    this.outputBuffers = outputBuffers;
    this.decoder = new TextDecoder("utf-8");
  }
  writev(iovs) {
    const totalBufferSize = iovs.reduce((acc, iov) => acc + iov.byteLength, 0);
    let offset = 0;
    const concatBuffer = new Uint8Array(totalBufferSize);
    for (const buffer of iovs) {
      concatBuffer.set(buffer, offset);
      offset += buffer.byteLength;
    }
    if (this.outputBuffers) {
      this.handler(concatBuffer);
    } else {
      const lines = this.decoder.decode(concatBuffer);
      this.handler(lines);
    }
    return concatBuffer.length;
  }
  readv(_iovs) {
    return 0;
  }
  close() {
  }
};
var ReadableTextProxy = class {
  constructor(consume) {
    this.consume = consume;
    this.encoder = new TextEncoder();
    this.pending = null;
  }
  writev(_iovs) {
    return 0;
  }
  consumePending(pending, requestLength) {
    if (pending.byteLength < requestLength) {
      this.pending = null;
      return pending;
    } else {
      const result = pending.slice(0, requestLength);
      this.pending = pending.slice(requestLength);
      return result;
    }
  }
  readv(iovs) {
    let read = 0;
    for (const buffer of iovs) {
      let remaining = buffer.byteLength;
      if (this.pending) {
        const consumed = this.consumePending(this.pending, remaining);
        buffer.set(consumed, 0);
        remaining -= consumed.byteLength;
        read += consumed.byteLength;
      }
      while (remaining > 0) {
        const newData = this.consume();
        let bytes;
        if (newData instanceof Uint8Array) {
          bytes = newData;
        } else {
          bytes = this.encoder.encode(newData);
        }
        if (bytes.length == 0) {
          return read;
        }
        if (bytes.length > remaining) {
          buffer.set(bytes.slice(0, remaining), buffer.byteLength - remaining);
          this.pending = bytes.slice(remaining);
          read += remaining;
          remaining = 0;
        } else {
          buffer.set(bytes, buffer.byteLength - remaining);
          read += bytes.length;
          remaining -= bytes.length;
        }
      }
    }
    return read;
  }
  close() {
  }
};
function lineBuffered(write2) {
  const decoder = new TextDecoder("utf-8", { fatal: false });
  let pending = "";
  const emitCompleteLines = () => {
    var _a;
    const lines = pending.split("\n");
    pending = (_a = lines.pop()) !== null && _a !== void 0 ? _a : "";
    for (const line of lines) {
      write2(line);
    }
  };
  const handler = (chunk) => {
    if (typeof chunk === "string") {
      pending += decoder.decode() + chunk;
    } else {
      pending += decoder.decode(chunk, { stream: true });
    }
    emitCompleteLines();
  };
  handler.flush = () => {
    pending += decoder.decode();
    if (pending.length > 0) {
      write2(pending);
      pending = "";
    }
  };
  return handler;
}
function bindStdio(useOptions = {}) {
  const outputBuffers = useOptions.outputBuffers || false;
  return [
    new ReadableTextProxy(useOptions.stdin || (() => {
      return "";
    })),
    new WritableTextProxy(useOptions.stdout || console.log, outputBuffers),
    new WritableTextProxy(useOptions.stderr || console.error, outputBuffers)
  ];
}
function useStdio(useOptions = {}) {
  return (options, abi, memoryView) => {
    const fdTable = bindStdio(useOptions);
    return {
      fd_fdstat_get: (fd, buf) => {
        const fdEntry = fdTable[fd];
        if (!fdEntry)
          return WASIAbi.WASI_ERRNO_BADF;
        const view = memoryView();
        abi.writeFdstat(view, buf, WASIAbi.WASI_FILETYPE_CHARACTER_DEVICE, 0);
        return WASIAbi.WASI_ESUCCESS;
      },
      fd_filestat_get: (fd, buf) => {
        const fdEntry = fdTable[fd];
        if (!fdEntry)
          return WASIAbi.WASI_ERRNO_BADF;
        const view = memoryView();
        abi.writeFilestat(view, buf, WASIAbi.WASI_FILETYPE_CHARACTER_DEVICE);
        return WASIAbi.WASI_ESUCCESS;
      },
      fd_prestat_get: (fd, buf) => {
        return WASIAbi.WASI_ERRNO_BADF;
      },
      fd_prestat_dir_name: (fd, buf) => {
        return WASIAbi.WASI_ERRNO_BADF;
      },
      fd_write: (fd, iovs, iovsLen, nwritten) => {
        const fdEntry = fdTable[fd];
        if (!fdEntry)
          return WASIAbi.WASI_ERRNO_BADF;
        const view = memoryView();
        const iovsBuffers = abi.iovViews(view, iovs, iovsLen);
        const writtenValue = fdEntry.writev(iovsBuffers);
        view.setUint32(nwritten, writtenValue, true);
        return WASIAbi.WASI_ESUCCESS;
      },
      fd_read: (fd, iovs, iovsLen, nread) => {
        const fdEntry = fdTable[fd];
        if (!fdEntry)
          return WASIAbi.WASI_ERRNO_BADF;
        const view = memoryView();
        const iovsBuffers = abi.iovViews(view, iovs, iovsLen);
        const readValue = fdEntry.readv(iovsBuffers);
        view.setUint32(nread, readValue, true);
        return WASIAbi.WASI_ESUCCESS;
      }
    };
  };
}
var RIGHTS = {
  FD_DATASYNC: BigInt(1 << 0),
  FD_READ: BigInt(1 << 1),
  FD_SEEK: BigInt(1 << 2),
  FD_FDSTAT_SET_FLAGS: BigInt(1 << 3),
  FD_SYNC: BigInt(1 << 4),
  FD_TELL: BigInt(1 << 5),
  FD_WRITE: BigInt(1 << 6),
  FD_ADVISE: BigInt(1 << 7),
  FD_ALLOCATE: BigInt(1 << 8),
  PATH_CREATE_DIRECTORY: BigInt(1 << 9),
  PATH_CREATE_FILE: BigInt(1 << 10),
  PATH_LINK_SOURCE: BigInt(1 << 11),
  PATH_LINK_TARGET: BigInt(1 << 12),
  PATH_OPEN: BigInt(1 << 13),
  FD_READDIR: BigInt(1 << 14),
  PATH_READLINK: BigInt(1 << 15),
  PATH_RENAME_SOURCE: BigInt(1 << 16),
  PATH_RENAME_TARGET: BigInt(1 << 17),
  PATH_FILESTAT_GET: BigInt(1 << 18),
  PATH_FILESTAT_SET_SIZE: BigInt(1 << 19),
  PATH_FILESTAT_SET_TIMES: BigInt(1 << 20),
  FD_FILESTAT_GET: BigInt(1 << 21),
  FD_FILESTAT_SET_SIZE: BigInt(1 << 22),
  FD_FILESTAT_SET_TIMES: BigInt(1 << 23),
  PATH_SYMLINK: BigInt(1 << 24),
  PATH_REMOVE_DIRECTORY: BigInt(1 << 25),
  PATH_UNLINK_FILE: BigInt(1 << 26),
  POLL_FD_READWRITE: BigInt(1 << 27),
  SOCK_SHUTDOWN: BigInt(1 << 28),
  SOCK_ACCEPT: BigInt(1 << 29)
};
var BIG_ZERO = BigInt(0);
var ALL_RIGHTS = BigInt((1 << 30) - 1);
var FILE_RIGHTS = RIGHTS.FD_DATASYNC | RIGHTS.FD_READ | RIGHTS.FD_SEEK | RIGHTS.FD_FDSTAT_SET_FLAGS | RIGHTS.FD_SYNC | RIGHTS.FD_TELL | RIGHTS.FD_WRITE | RIGHTS.FD_ADVISE | RIGHTS.FD_ALLOCATE | RIGHTS.FD_FILESTAT_GET | RIGHTS.FD_FILESTAT_SET_SIZE | RIGHTS.FD_FILESTAT_SET_TIMES | RIGHTS.POLL_FD_READWRITE;
var DIRECTORY_RIGHTS = ALL_RIGHTS ^ (RIGHTS.FD_SEEK | RIGHTS.FD_TELL | RIGHTS.FD_WRITE | RIGHTS.FD_ALLOCATE | RIGHTS.FD_FILESTAT_SET_SIZE);
var MEMFS_DEV = BigInt(1);
var MAX_FILE_SIZE = Number.MAX_SAFE_INTEGER;

// node_modules/uwasi/lib/esm/features/poll.js
function defaultSleep(milliseconds) {
  if (milliseconds <= 0)
    return;
  if (typeof SharedArrayBuffer !== "undefined" && typeof Atomics !== "undefined") {
    try {
      const shared = new Int32Array(new SharedArrayBuffer(4));
      Atomics.wait(shared, 0, 0, milliseconds);
      return;
    } catch (_a) {
    }
  }
  const deadline = performance.now() + milliseconds;
  while (performance.now() < deadline) {
  }
}
function clockNowNs(clockId) {
  switch (clockId) {
    case WASIAbi.WASI_CLOCK_MONOTONIC:
    case WASIAbi.WASI_CLOCK_PROCESS_CPUTIME_ID:
    case WASIAbi.WASI_CLOCK_THREAD_CPUTIME_ID:
      return msToNs(performance.now());
    case WASIAbi.WASI_CLOCK_REALTIME:
      return msToNs(Date.now());
    default:
      return null;
  }
}
function msToNs(ms) {
  const msInt = Math.trunc(ms);
  const decimal = BigInt(Math.round((ms - msInt) * 1e6));
  return BigInt(msInt) * BigInt(1e6) + decimal;
}
function nsToMs(ns) {
  return Number(ns) / 1e6;
}
function usePoll(useOptions = {}) {
  return (options, abi, memoryView) => {
    const sleep = useOptions.sleep || defaultSleep;
    const fdReadiness = useOptions.fdReadiness;
    return {
      sched_yield: () => {
        return WASIAbi.WASI_ESUCCESS;
      },
      poll_oneoff: (subscriptionsPtr, eventsPtr, nsubscriptions, neventsPtr) => {
        if (nsubscriptions === 0)
          return WASIAbi.WASI_ERRNO_INVAL;
        const view = memoryView();
        const subscriptions = abi.readSubscriptions(view, subscriptionsPtr, nsubscriptions);
        const staticEvents = [];
        const fdSubscriptions = [];
        const clockWaits = [];
        for (const subscription of subscriptions) {
          switch (subscription.type) {
            case "fd_read":
            case "fd_write":
              fdSubscriptions.push(subscription);
              break;
            case "clock": {
              const now = clockNowNs(subscription.clockId);
              if (now === null) {
                staticEvents.push({
                  userdata: subscription.userdata,
                  error: WASIAbi.WASI_ENOSYS,
                  type: WASIAbi.WASI_EVENTTYPE_CLOCK
                });
                break;
              }
              const isAbsolute = (subscription.flags & WASIAbi.WASI_SUBCLOCKFLAGS_ABSTIME) !== 0;
              const deadline = isAbsolute ? subscription.timeout : now + subscription.timeout;
              clockWaits.push({
                subscription,
                remainingNs: () => {
                  const current = clockNowNs(subscription.clockId);
                  return current === null ? BigInt(0) : deadline - current;
                }
              });
              break;
            }
            case "unknown":
              return WASIAbi.WASI_ERRNO_INVAL;
          }
        }
        const readyFdEvents = () => {
          var _a, _b, _c;
          const events2 = [];
          for (const subscription of fdSubscriptions) {
            const isRead = subscription.type === "fd_read";
            const probed = !fdReadiness ? null : isRead ? (_a = fdReadiness.read) === null || _a === void 0 ? void 0 : _a.call(fdReadiness, subscription.fd) : (_b = fdReadiness.write) === null || _b === void 0 ? void 0 : _b.call(fdReadiness, subscription.fd);
            const state = probed || {
              ready: true,
              nbytes: isRead ? 1 : 65536
            };
            if (!state.ready)
              continue;
            events2.push({
              userdata: subscription.userdata,
              error: WASIAbi.WASI_ESUCCESS,
              type: isRead ? WASIAbi.WASI_EVENTTYPE_FD_READ : WASIAbi.WASI_EVENTTYPE_FD_WRITE,
              nbytes: BigInt((_c = state.nbytes) !== null && _c !== void 0 ? _c : isRead ? 1 : 65536),
              hangup: state.hangup
            });
          }
          return events2;
        };
        const expiredClockEvents = () => {
          const events2 = [];
          for (let i = clockWaits.length - 1; i >= 0; i--) {
            if (clockWaits[i].remainingNs() <= BigInt(0)) {
              events2.push({
                userdata: clockWaits[i].subscription.userdata,
                error: WASIAbi.WASI_ESUCCESS,
                type: WASIAbi.WASI_EVENTTYPE_CLOCK
              });
              clockWaits.splice(i, 1);
            }
          }
          return events2;
        };
        let events = [
          ...staticEvents,
          ...readyFdEvents(),
          ...expiredClockEvents()
        ];
        while (events.length === 0) {
          let timeoutMs = null;
          if (clockWaits.length > 0) {
            let earliestNs = clockWaits[0].remainingNs();
            for (const wait of clockWaits) {
              const remaining = wait.remainingNs();
              if (remaining < earliestNs)
                earliestNs = remaining;
            }
            timeoutMs = Math.ceil(nsToMs(earliestNs));
          }
          if (fdSubscriptions.length > 0 && (fdReadiness === null || fdReadiness === void 0 ? void 0 : fdReadiness.wait)) {
            fdReadiness.wait(timeoutMs);
          } else if (timeoutMs !== null) {
            sleep(timeoutMs);
          } else {
            return WASIAbi.WASI_ERRNO_NOTSUP;
          }
          events = [...readyFdEvents(), ...expiredClockEvents()];
        }
        for (let i = 0; i < events.length; i++) {
          abi.writeEvent(view, eventsPtr + i * WASIAbi.event_t.size, events[i]);
        }
        view.setUint32(neventsPtr, events.length, true);
        return WASIAbi.WASI_ESUCCESS;
      }
    };
  };
}

// node_modules/uwasi/lib/esm/features/proc.js
function useProc() {
  return (options, abi, memoryView) => {
    return {
      proc_exit: (code) => {
        throw new WASIProcExit(code);
      },
      proc_raise: (signal) => {
        throw new WASIProcExit(128 + signal);
      }
    };
  };
}

// node_modules/uwasi/lib/esm/features/random.js
function useRandom(useOptions = {}) {
  const randomFillSync = useOptions.randomFillSync || ((buffer) => {
    for (let offset = 0; offset < buffer.length; offset += 65536) {
      crypto.getRandomValues(buffer.subarray(offset, offset + 65536));
    }
  });
  return (options, abi, memoryView) => {
    return {
      random_get: (bufferOffset, length) => {
        const view = memoryView();
        const buffer = new Uint8Array(view.buffer, bufferOffset, length);
        randomFillSync(buffer);
        return WASIAbi.WASI_ESUCCESS;
      }
    };
  };
}

// node_modules/uwasi/lib/esm/input_channel.js
var HEADER_BYTES = 4 * Int32Array.BYTES_PER_ELEMENT;

// node_modules/uwasi/lib/esm/index.js
function isEmpty(value) {
  for (const _ in value)
    return false;
  return true;
}
var WASI = class {
  constructor(options) {
    this.instance = null;
    this.isStarted = false;
    this.wasiImport = {};
    const abi = new WASIAbi();
    if (options && options.features) {
      const importProviders = {};
      for (const useFeature of options.features) {
        const featureName = useFeature.name || "Unknown feature";
        const imports = useFeature(options, abi, this.view.bind(this));
        if (typeof imports === "function" && isEmpty(imports)) {
          const name = useFeature.name;
          throw new TypeError(name ? `uwasi: \`${name}\` was passed to the features array without being called. Write \`${name}(...)\`.` : "uwasi: a feature was passed to the features array without being called. Call it, and pass the result.");
        }
        for (const key in imports) {
          importProviders[key] = featureName;
        }
        this.wasiImport = Object.assign(Object.assign({}, this.wasiImport), imports);
      }
    }
    for (const key of WASIAbi.IMPORT_FUNCTIONS) {
      if (!(key in this.wasiImport)) {
        this.wasiImport[key] = () => {
          return WASIAbi.WASI_ENOSYS;
        };
      }
    }
  }
  view() {
    if (!this.instance) {
      throw new Error("wasi.start() or wasi.initialize() has not been called");
    }
    if (!this.instance.exports.memory) {
      throw new Error("instance.exports.memory is undefined");
    }
    if (!(this.instance.exports.memory instanceof WebAssembly.Memory)) {
      throw new Error("instance.exports.memory is not a WebAssembly.Memory");
    }
    return new DataView(this.instance.exports.memory.buffer);
  }
  /**
   * Bind `instance` for syscalls without invoking `_start` or `_initialize`.
   *
   * `start()` and `initialize()` each run one and refuse a second call, so a
   * host instantiating the same module again — one instance per thread — has
   * no other way to point the syscalls at the new memory.
   */
  setInstance(instance) {
    this.instance = instance;
  }
  /**
   * Attempt to begin execution of `instance` as a WASI command by invoking its`_start()` export. If `instance` does not contain a `_start()` export, or if`instance` contains an `_initialize()`
   * export, then an exception is thrown.
   *
   * `start()` requires that `instance` exports a [`WebAssembly.Memory`](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/WebAssembly/Memory) named`memory`. If
   * `instance` does not have a `memory` export an exception is thrown.
   *
   * If `start()` is called more than once, an exception is thrown.
   */
  start(instance) {
    if (this.isStarted) {
      throw new Error("wasi.start() or wasi.initialize() has already been called");
    }
    this.isStarted = true;
    this.instance = instance;
    if (!this.instance.exports._start) {
      throw new Error("instance.exports._start is undefined");
    }
    if (typeof this.instance.exports._start !== "function") {
      throw new Error("instance.exports._start is not a function");
    }
    try {
      this.instance.exports._start();
      return WASIAbi.WASI_ESUCCESS;
    } catch (e) {
      if (e instanceof WASIProcExit) {
        return e.code;
      }
      throw e;
    }
  }
  /**
   * Attempt to initialize `instance` as a WASI reactor by invoking its`_initialize()` export, if it is present. If `instance` contains a `_start()`export, then an exception is thrown.
   *
   * `initialize()` requires that `instance` exports a [`WebAssembly.Memory`](https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/WebAssembly/Memory) named`memory`.
   * If `instance` does not have a `memory` export an exception is thrown.
   *
   * If `initialize()` is called more than once, an exception is thrown.
   */
  initialize(instance) {
    if (this.isStarted) {
      throw new Error("wasi.start() or wasi.initialize() has already been called");
    }
    this.isStarted = true;
    this.instance = instance;
    if (!this.instance.exports._initialize) {
      throw new Error("instance.exports._initialize is undefined");
    }
    if (typeof this.instance.exports._initialize !== "function") {
      throw new Error("instance.exports._initialize is not a function");
    }
    this.instance.exports._initialize();
  }
};

// vendor/javascriptkit/platforms/uwasi.js
function browserMainThreadSleep() {
  if (typeof document === "undefined") return void 0;
  return (milliseconds) => {
    throw new Error(
      `A WASI poll_oneoff wait of ${milliseconds}ms cannot block the browser main thread. Run the guest in a worker to support blocking waits.`
    );
  };
}
function createUwasi(runtime, options) {
  const args = options.args ?? [];
  const onStdoutLine = options.onStdoutLine ?? ((line) => console.log(line));
  const onStderrLine = options.onStderrLine ?? ((line) => console.error(line));
  const stdio = {
    stdin: () => "",
    stdout: runtime.lineBuffered(onStdoutLine),
    stderr: runtime.lineBuffered(onStderrLine),
    outputBuffers: true
  };
  const fileSystem = runtime.MemoryFileSystem ? new runtime.MemoryFileSystem({ "/": "/" }) : void 0;
  const wasi = new runtime.WASI({
    args: [options.modulePath, ...args],
    env: {},
    features: [
      fileSystem ? runtime.useMemoryFS({
        withFileSystem: fileSystem,
        withStdio: stdio
      }) : runtime.useStdio(stdio),
      runtime.useArgs(),
      runtime.useEnviron(),
      runtime.useClock(),
      runtime.usePoll({ sleep: options.sleep }),
      runtime.useProc(),
      runtime.useRandom()
    ]
  });
  if (fileSystem && options.withExtractFile) {
    Object.assign(wasi, {
      extractFile(filePath) {
        const node = fileSystem.lookup(filePath);
        return node && node.type === "file" ? node.content : void 0;
      }
    });
  }
  return { wasi, fileSystem };
}

// vendor/javascriptkit/platforms/browser.js
var uwasiRuntime = { WASI, lineBuffered, useStdio, useArgs, useEnviron, useClock, usePoll, useProc, useRandom };
async function defaultBrowserSetup(options) {
  const args = options.args ?? [];
  const onStdoutLine = options.onStdoutLine ?? ((line) => console.log(line));
  const onStderrLine = options.onStderrLine ?? ((line) => console.error(line));
  const { wasi } = createUwasi(uwasiRuntime, {
    modulePath: MODULE_PATH,
    args,
    onStdoutLine,
    onStderrLine,
    sleep: browserMainThreadSleep()
  });
  return {
    module: options.module,
    wasi
  };
}

// vendor/javascriptkit/index.js
async function initBrowser(_options) {
  const options = _options || {};
  let module = options.module;
  if (!module) {
    module = fetch(new URL("app.wasm", import.meta.url));
  }
  const instantiateOptions = await defaultBrowserSetup({
    module
  });
  return await instantiate(instantiateOptions);
}
async function init(options) {
  return initBrowser(options);
}

// src/protocol.ts
var FrameHeader = {
  /** The two magic bytes that open every frame, `0x55 0x49` ("UI"). */
  magic: [85, 73],
  /** The patch protocol version this renderer speaks. */
  protocolVersion: 9,
  /** The oldest version it reads: v3 to v9 only add to v2, so a v2 build's frames read the same. */
  oldestVersion: 2,
  /** The frame kind of a patch batch, the only kind in version 1. */
  patchBatchKind: 1,
  /** The size of the frame header in bytes. */
  byteCount: 8
};
var Opcode = {
  defineString: 1,
  create: 2,
  createText: 3,
  setText: 4,
  setProp: 5,
  setStyle: 6,
  setClass: 7,
  insert: 8,
  remove: 9,
  listen: 10,
  unlisten: 11,
  call: 12,
  setInputValue: 13,
  animate: 14,
  leave: 15,
  refuseDrops: 16
};
var MAX_UNSIGNED = Number.MAX_SAFE_INTEGER;
var ProtocolError = class extends Error {
  code;
  offset;
  constructor(code, offset, reason) {
    super(`${reason ?? code} at offset ${offset}`);
    this.name = "ProtocolError";
    this.code = code;
    this.offset = offset;
  }
};

// src/events.ts
var MODIFIERS = [
  ["alt", "altKey"],
  ["ctrl", "ctrlKey"],
  ["meta", "metaKey"],
  ["shift", "shiftKey"]
];
function eventMessage(handler, kind, event, element, state) {
  switch (kind) {
    case "input":
      state.reportedSeq += 1;
      return JSON.stringify({ t: "event", h: handler, kind, value: valueOf(element), seq: state.reportedSeq });
    case "change":
      return JSON.stringify({ t: "event", h: handler, kind, value: valueOf(element), seq: state.reportedSeq });
    case "keydown":
    case "keyup": {
      const keyboard = event;
      const mods = MODIFIERS.filter(([, property]) => keyboard[property]).map(([name]) => name);
      return JSON.stringify({ t: "event", h: handler, kind, key: keyboard.key, mods });
    }
    case "spar-drop": {
      const detail = event.detail;
      const x = typeof detail?.x === "number" && Number.isFinite(detail.x) ? detail.x : 0;
      const y = typeof detail?.y === "number" && Number.isFinite(detail.y) ? detail.y : 0;
      return JSON.stringify({ t: "event", h: handler, kind, x, y });
    }
    case "popstate": {
      const state2 = event.state;
      const index = typeof state2?.spar === "number" ? String(state2.spar) : element.ownerDocument.defaultView?.location.hash ?? "";
      return JSON.stringify({ t: "event", h: handler, kind, value: index });
    }
    default: {
      const detail = event.detail;
      return typeof detail === "string" ? JSON.stringify({ t: "event", h: handler, kind, value: detail }) : JSON.stringify({ t: "event", h: handler, kind });
    }
  }
}
function valueOf(element) {
  const value = element.value;
  return typeof value === "string" ? value : "";
}

// src/clipped-text.ts
var LIMITED = ".spar-line-limited";
var MEASURING = "spar-line-measuring";
function isCut(text) {
  if (text.scrollWidth > text.clientWidth) {
    return true;
  }
  const clipped = text.getBoundingClientRect().height;
  text.classList.add(MEASURING);
  const full = text.getBoundingClientRect().height;
  text.classList.remove(MEASURING);
  return full > clipped;
}
var ClippedText = class {
  /** The texts this set a title on. */
  titled = /* @__PURE__ */ new WeakSet();
  listener = (event) => this.pointerOver(event);
  document;
  constructor(document2) {
    this.document = document2;
    document2.addEventListener("pointerover", this.listener, true);
  }
  close() {
    this.document.removeEventListener("pointerover", this.listener, true);
  }
  pointerOver(event) {
    const target = event.target;
    const text = target?.closest?.(".spar-text");
    if (text === null || text === void 0 || text.closest(LIMITED) === null) {
      return;
    }
    const style = text.ownerDocument.defaultView?.getComputedStyle(text);
    const clips = style !== void 0 && style.overflowX === "hidden";
    if (clips && isCut(text)) {
      text.title = text.textContent ?? "";
      this.titled.add(text);
    } else if (this.titled.has(text)) {
      text.removeAttribute("title");
      this.titled.delete(text);
    }
  }
};

// src/fits.ts
var TOLERANCE = 1 / 32;
function chooseFit(ideals, offered, axes) {
  if (ideals.length === 0) {
    return -1;
  }
  const index = ideals.findIndex((ideal) => {
    const wide = !axes.horizontal || offered.width === null || ideal.width <= offered.width + TOLERANCE;
    const tall = !axes.vertical || offered.height === null || ideal.height <= offered.height + TOLERANCE;
    return wide && tall;
  });
  return index >= 0 ? index : ideals.length - 1;
}
function parseFitAxes(value) {
  const names = (value ?? "").split(/\s+/);
  const horizontal = names.includes("horizontal");
  const vertical = names.includes("vertical");
  return horizontal || vertical ? { horizontal, vertical } : { horizontal: true, vertical: true };
}
var CONTAINER = "[data-spar-fits]";
var MEASURING2 = [
  ["position", "absolute"],
  ["visibility", "hidden"],
  ["pointer-events", "none"],
  ["inset-inline-start", "0"],
  ["inset-block-start", "0"],
  ["width", "max-content"],
  ["max-width", "none"]
];
var KEPT = /* @__PURE__ */ new Set(["width", "max-width"]);
var PROBE = "spar-fits-probe";
function isElement(node) {
  return node.nodeType === 1;
}
function containersAround(node) {
  const result = [];
  let element = isElement(node) ? node : node.parentElement;
  while (element !== null) {
    const container = element.closest(CONTAINER);
    if (container === null) {
      break;
    }
    result.push(container);
    element = container.parentElement;
  }
  return result;
}
var ViewsThatFit = class {
  root;
  mutations;
  resizes;
  watched = /* @__PURE__ */ new Set();
  /**
   * The element each container is watched through. A container is not observed itself: deciding
   * can change its height, which a resize observer's callback may not do to what it observes
   * without a "loop completed with undelivered notifications" error. A probe is an empty, hidden
   * child as wide as the container, and as tall only where the height is offered, so the choice
   * never changes its size.
   */
  probes = /* @__PURE__ */ new Map();
  fontListener = () => this.evaluateAll();
  closed = false;
  constructor(root) {
    this.root = root;
    const view = root.ownerDocument.defaultView;
    this.mutations = view?.MutationObserver === void 0 ? null : new view.MutationObserver((records) => this.mutated(records));
    this.mutations?.observe(root, {
      subtree: true,
      childList: true,
      characterData: true,
      attributes: true,
      attributeFilter: ["data-spar-fits", "class", "style"]
    });
    this.resizes = view?.ResizeObserver === void 0 ? null : new view.ResizeObserver((entries) => this.resized(entries));
    root.ownerDocument.fonts?.addEventListener?.("loadingdone", this.fontListener);
  }
  /** Stops watching, as the session closes. Candidates keep the state they were left in. */
  close() {
    this.closed = true;
    this.mutations?.disconnect();
    this.resizes?.disconnect();
    this.root.ownerDocument.fonts?.removeEventListener?.("loadingdone", this.fontListener);
    for (const container of this.watched) {
      for (const child of Array.from(container.children)) {
        child.removeAttribute("hidden");
      }
      this.probes.get(container)?.remove();
    }
    this.watched.clear();
    this.probes.clear();
  }
  mutated(records) {
    this.settle(this.collect(records));
  }
  /** The containers the records touch, and each one in a subtree they add. */
  collect(records) {
    const dirty = /* @__PURE__ */ new Set();
    for (const record2 of records) {
      for (const container of containersAround(record2.target)) {
        dirty.add(container);
      }
      for (const added of Array.from(record2.addedNodes)) {
        if (!isElement(added)) {
          continue;
        }
        for (const inner of Array.from(added.querySelectorAll(CONTAINER))) {
          dirty.add(inner);
        }
        for (const container of containersAround(added)) {
          dirty.add(container);
        }
      }
    }
    return dirty;
  }
  resized(entries) {
    const dirty = /* @__PURE__ */ new Set();
    for (const entry of entries) {
      const container = entry.target.parentElement;
      if (container !== null && this.watched.has(container)) {
        dirty.add(container);
      }
    }
    this.settle(dirty);
  }
  evaluateAll() {
    if (!this.closed) {
      this.settle(new Set(this.watched));
    }
  }
  /** Decides each dirty container, innermost first, then discards what deciding itself changed. */
  settle(dirty) {
    if (this.closed) {
      return;
    }
    for (const container of this.collect(this.mutations?.takeRecords() ?? [])) {
      dirty.add(container);
    }
    for (const container of this.watched) {
      if (!container.isConnected) {
        this.watched.delete(container);
        const probe = this.probes.get(container);
        if (probe !== void 0) {
          this.resizes?.unobserve(probe);
          this.probes.delete(container);
        }
      }
    }
    const ordered = [...dirty].filter((container) => container.isConnected);
    ordered.sort((a, b) => a.contains(b) ? 1 : b.contains(a) ? -1 : 0);
    for (const container of ordered) {
      if (!this.watched.has(container)) {
        this.watched.add(container);
        const probe = container.ownerDocument.createElement("div");
        probe.className = PROBE;
        probe.setAttribute("aria-hidden", "true");
        container.append(probe);
        this.probes.set(container, probe);
        this.resizes?.observe(probe);
      }
      this.decide(container);
    }
    this.mutations?.takeRecords();
  }
  decide(container) {
    const view = container.ownerDocument.defaultView;
    if (view === null || container.getClientRects().length === 0) {
      return;
    }
    const axes = parseFitAxes(container.getAttribute("data-spar-fits"));
    const candidates = Array.from(container.children).filter((child) => isElement(child) && !child.classList.contains(PROBE));
    if (candidates.length === 0) {
      return;
    }
    const active = container.ownerDocument.activeElement;
    const focused = active === null ? void 0 : candidates.find((candidate) => candidate.contains(active));
    const computed = view.getComputedStyle(container);
    const size = { width: Number.parseFloat(computed.width), height: Number.parseFloat(computed.height) };
    const chain = axes.vertical ? ancestorHeights(container) : [];
    let releaseHeight = setStyles(container, [["min-height", `${size.height}px`]]);
    const width = axes.horizontal ? emptyWidth(container, view, candidates, focused) : null;
    const releaseWidth = setStyles(container, [["min-width", `${size.width}px`]]);
    try {
      let height = null;
      if (axes.vertical) {
        releaseHeight();
        height = this.offeredHeight(container, view, size, chain, focused);
        releaseHeight = setStyles(container, [["min-height", `${size.height}px`]]);
      }
      this.probes.get(container)?.classList.toggle(`${PROBE}-tall`, height !== null);
      const ideals = candidates.map((candidate) => this.ideal(candidate, view, candidate === focused));
      const chosen = chooseFit(ideals, { width, height }, axes);
      candidates.forEach((candidate, index) => {
        if (candidate.hidden !== (index !== chosen)) {
          candidate.hidden = index !== chosen;
        }
      });
    } finally {
      releaseHeight();
      releaseWidth();
    }
    if (focused !== void 0 && !focused.hidden && active !== null && active.isConnected && container.ownerDocument.activeElement !== active) {
      active.focus?.({ preventScroll: true });
    }
  }
  /**
   * The height a vertically measured container is offered: its height with nothing in it, or
   * `null` where nothing gives it room. The container's own height is free here; `chain` is the
   * height of each element around it, read before anything changed.
   */
  offeredHeight(container, view, size, chain, focused) {
    const releaseGrowth = setStyles(container, [["min-height", `${size.height + 1}px`]]);
    let bound = null;
    for (const [element, before] of chain) {
      if (element.getBoundingClientRect().height <= before + TOLERANCE) {
        bound = element;
        break;
      }
      if (element.classList.contains("spar-scroll-content") && element.parentElement?.classList.contains("spar-scroll-y") === true) {
        break;
      }
    }
    releaseGrowth();
    if (bound === null) {
      return null;
    }
    const restores = Array.from(container.children).filter((child) => isElement(child) && !child.classList.contains(PROBE) && !child.hidden).map((candidate) => measuring(candidate, view, candidate === focused));
    const height = container.getBoundingClientRect().height;
    for (const restore of restores) {
      restore();
    }
    return height > TOLERANCE ? height : null;
  }
  /** A candidate's max-content size, measured out of the flow, and unseen unless it holds the focus. */
  ideal(candidate, view, focused) {
    const wasHidden = candidate.hidden;
    if (wasHidden) {
      candidate.hidden = false;
    }
    const restore = measuring(candidate, view, focused);
    const rect = candidate.getBoundingClientRect();
    restore();
    if (wasHidden) {
      candidate.hidden = true;
    }
    return { width: rect.width, height: rect.height };
  }
};
function setStyles(element, properties, kept = /* @__PURE__ */ new Set()) {
  const style = element.style;
  const hadStyle = element.hasAttribute("style");
  const saved = properties.map(([name]) => [name, style.getPropertyValue(name), style.getPropertyPriority(name)]);
  for (const [name, value] of properties) {
    if (!kept.has(name) || style.getPropertyValue(name) === "") {
      style.setProperty(name, value);
    }
  }
  return () => {
    for (const [name, value, priority] of saved) {
      if (value === "") {
        style.removeProperty(name);
      } else {
        style.setProperty(name, value, priority);
      }
    }
    if (!hadStyle && element.getAttribute("style") === "") {
      element.removeAttribute("style");
    }
  };
}
function measuring(candidate, view, focused) {
  const contents = view.getComputedStyle(candidate).display === "contents";
  const properties = [
    ...MEASURING2.filter(([name]) => !focused || name !== "visibility"),
    ...contents ? [["display", "flex"], ["flex-direction", "column"]] : []
  ];
  return setStyles(candidate, properties, KEPT);
}
function ancestorHeights(element) {
  const result = [];
  for (let ancestor = element.parentElement; ancestor !== null; ancestor = ancestor.parentElement) {
    if (ancestor.getClientRects().length > 0) {
      result.push([ancestor, ancestor.getBoundingClientRect().height]);
    }
  }
  return result;
}
function emptyWidth(container, view, candidates, focused) {
  const restores = candidates.filter((candidate) => !candidate.hidden).map((candidate) => measuring(candidate, view, candidate === focused));
  const width = container.getBoundingClientRect().width;
  for (const restore of restores) {
    restore();
  }
  return width > TOLERANCE ? width : null;
}

// src/placement.ts
function pointRect(x, y) {
  return { left: x, top: y, right: x, bottom: y };
}
function placeAt(anchor, size, view) {
  const left = Math.max(0, Math.min(anchor.left, view.width - size.width));
  const below = anchor.bottom;
  const top = below + size.height <= view.height || anchor.top < size.height ? below : anchor.top - size.height;
  return { left, top: Math.max(0, top) };
}
function fitHeight(anchor, height, view, margin) {
  const below = view.height - anchor.bottom - margin;
  const above = anchor.top - margin;
  return height <= below || height <= above ? height : Math.max(0, Math.min(height, Math.max(below, above)));
}
function placeFixed(element, anchor, view) {
  element.style.position = "fixed";
  element.style.margin = "0";
  const { left, top } = placeAt(anchor, element.getBoundingClientRect(), view);
  element.style.left = `${left}px`;
  element.style.top = `${top}px`;
}
var OPPOSITE = { top: "bottom", bottom: "top", left: "right", right: "left" };
function placeBeside(anchor, size, view, preferred, options) {
  const { gap, margin, arrowInset } = options;
  const room = {
    top: anchor.top - gap - margin,
    bottom: view.height - anchor.bottom - gap - margin,
    left: anchor.left - gap - margin,
    right: view.width - anchor.right - gap - margin
  };
  const need = (side2) => side2 === "top" || side2 === "bottom" ? size.height : size.width;
  const opposite = OPPOSITE[preferred];
  const flips = room[preferred] < need(preferred) && (room[opposite] >= need(opposite) || room[opposite] > room[preferred]);
  const side = flips ? opposite : preferred;
  const clamp = (value, low, high) => Math.max(low, Math.min(value, Math.max(low, high)));
  if (side === "top" || side === "bottom") {
    const center2 = (anchor.left + anchor.right) / 2;
    const left2 = clamp(center2 - size.width / 2, margin, view.width - size.width - margin);
    const top2 = side === "bottom" ? anchor.bottom + gap : anchor.top - gap - size.height;
    return { left: left2, top: Math.max(0, top2), side, arrow: clamp(center2 - left2, arrowInset, size.width - arrowInset) };
  }
  const center = (anchor.top + anchor.bottom) / 2;
  const top = clamp(center - size.height / 2, margin, view.height - size.height - margin);
  const left = side === "right" ? anchor.right + gap : anchor.left - gap - size.width;
  return { left: Math.max(0, left), top, side, arrow: clamp(center - top, arrowInset, size.height - arrowInset) };
}

// src/menus.ts
var MENU_BUTTON = 'button[aria-haspopup="menu"]';
var ITEM = '[role="menuitem"], [role="menuitemcheckbox"], [role="menuitemradio"]';
var CHECKED_CHOICE = '[role="menuitemradio"][aria-checked="true"]';
var EDGE_MARGIN = 8;
function menuOf(button) {
  const next = button.nextElementSibling;
  return next?.getAttribute("role") === "menu" ? next : null;
}
function isElement2(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
function isFocusable(target) {
  return isElement2(target) && typeof target.focus === "function";
}
function isDisabled(item) {
  return item.getAttribute("aria-disabled") === "true" || item.hasAttribute("disabled");
}
function enabledItems(menu) {
  return [...menu.querySelectorAll(ITEM)].filter((item) => !isDisabled(item));
}
function keyShortcuts(element) {
  return (element.getAttribute("aria-keyshortcuts") ?? "").toLowerCase().split(/\s+/).filter(Boolean);
}
var Menus = class {
  root;
  document;
  /**
   * The menu that's open, and its owner: the menu button that opened it or, for a menu with no
   * button, the element the menu came from. Only a menu button carries `aria-expanded`.
   */
  open = null;
  /** What had the focus before it moved into a menu bar, where a choice gives it back. */
  returnFocus = null;
  /** Set while the renderer clicks a chosen item itself, so its own click isn't a new choice. */
  choosing = false;
  /** Whether Alt went down with no other key since, so its release moves into the menu bar. */
  altAlone = false;
  listeners = [];
  /** Whether F10 and Alt reach the menu bar from anywhere in the document. */
  documentKeys;
  /**
   * @param documentKeys Whether F10 and Alt reach a menu bar from anywhere in the document, as
   *   they do in an app's session; an extension instance's menus listen only within its root.
   */
  constructor(root, documentKeys) {
    this.root = root;
    this.document = root.ownerDocument;
    this.documentKeys = documentKeys;
    this.listen(root, "click", (event) => this.click(event), true);
    this.listen(root, "focusin", (event) => this.focusin(event), true);
    this.listen(root, "pointerover", (event) => this.pointerover(event), true);
    const keys = documentKeys ? this.document : root;
    this.listen(keys, "keydown", (event) => this.keydown(event), true);
    this.listen(keys, "keyup", (event) => this.keyup(event), true);
    this.listen(this.document, "pointerdown", (event) => this.pressed(event), true);
    this.listen(this.root, "toggle", (event) => this.toggled(event), true);
  }
  /** Removes every listener, as the session closes. */
  close() {
    for (const [target, type, listener, capture] of this.listeners) {
      target.removeEventListener(type, listener, capture);
    }
    this.listeners.length = 0;
  }
  listen(target, type, listener, capture) {
    target.addEventListener(type, listener, capture);
    this.listeners.push([target, type, listener, capture]);
  }
  inRoot(target) {
    return isElement2(target) && this.root.contains(target);
  }
  barOf(element) {
    return element.closest('[role="menubar"]');
  }
  barButtons(bar) {
    return [...bar.querySelectorAll(MENU_BUTTON)].filter((button) => this.barOf(button) === bar);
  }
  // MARK: Opening and closing
  openMenu(button, focus) {
    const menu = menuOf(button);
    if (menu === null) {
      return;
    }
    this.show(button, menu, focus);
  }
  /**
   * Opens a menu that has no button, such as a context menu, below `anchor`: the pointer's
   * rectangle or the element the menu came from. A second call replaces the menu that is open.
   * Choosing, Escape and a click outside close it as they do any menu; the focus goes back to
   * `owner`.
   */
  openAt(owner, menu, anchor, focus) {
    this.show(owner, menu, focus, anchor);
  }
  /**
   * Opens `menu` for `owner`, below the owner's rectangle or, for a menu with no button, below
   * `at`. A second opening for the same button only moves the focus.
   */
  show(owner, menu, focus, at) {
    if (at === void 0 && this.open?.owner === owner) {
      if (focus !== "none") {
        this.focusItem(menu, focus);
      }
      return;
    }
    this.closeMenu("none");
    const row = at === void 0 ? null : owner.closest(".spar-list-row");
    row?.setAttribute("data-spar-context", "");
    const manual = at !== void 0;
    if (manual) {
      menu.setAttribute("popover", "manual");
    }
    this.open = { owner, menu, row, manual };
    if (owner.matches(MENU_BUTTON)) {
      owner.setAttribute("aria-expanded", "true");
    }
    if (!menu.hasAttribute("tabindex")) {
      menu.tabIndex = -1;
    }
    menu.showPopover?.();
    const view = this.viewSize();
    const anchor = at ?? owner.getBoundingClientRect();
    menu.style.minWidth = at === void 0 ? `max(var(--spar-menu-min-width), ${anchor.right - anchor.left}px)` : "var(--spar-menu-min-width)";
    menu.style.maxHeight = `min(var(--spar-menu-max-height), ${Math.max(0, view.height - 2 * EDGE_MARGIN)}px)`;
    const room = fitHeight(anchor, menu.getBoundingClientRect().height, view, EDGE_MARGIN);
    if (room < menu.getBoundingClientRect().height) {
      menu.style.maxHeight = `${room}px`;
    }
    placeFixed(menu, anchor, view);
    if (focus === "none") {
      menu.focus({ preventScroll: true });
    } else {
      this.focusItem(menu, focus);
    }
  }
  viewSize() {
    const view = this.document.defaultView;
    return { width: view?.innerWidth ?? 0, height: view?.innerHeight ?? 0 };
  }
  /**
   * Closes the open menu, and moves the focus: to its button, or to what had the focus before
   * the menu bar, or nowhere.
   */
  closeMenu(focus) {
    const open = this.open;
    if (open === null) {
      return;
    }
    this.open = null;
    open.row?.removeAttribute("data-spar-context");
    if (open.owner.matches(MENU_BUTTON)) {
      open.owner.setAttribute("aria-expanded", "false");
    }
    if (open.menu.matches(":popover-open")) {
      open.menu.hidePopover?.();
    }
    if (focus === "button") {
      open.owner.focus();
    } else if (focus === "return") {
      const target = this.returnFocus;
      this.returnFocus = null;
      if (target !== null && target.isConnected) {
        target.focus();
      } else {
        open.owner.focus();
      }
    }
  }
  /** Focuses the first or last available item; opening at "first" prefers a checked choice. */
  focusItem(menu, which) {
    const items = enabledItems(menu);
    const checked = items.find((item) => item.matches(CHECKED_CHOICE));
    (which === "first" ? checked ?? items[0] : items.at(-1))?.focus();
  }
  /** Chooses an item: the menu closes, the focus goes back where it was, and Swift hears a click. */
  choose(item) {
    if (isDisabled(item)) {
      return;
    }
    const inBar = this.open !== null && this.barOf(this.open.owner) !== null;
    this.closeMenu(inBar ? "return" : "button");
    this.choosing = true;
    try {
      item.click();
    } finally {
      this.choosing = false;
    }
  }
  // MARK: Events
  click(event) {
    const target = event.target;
    if (!this.inRoot(target)) {
      return;
    }
    const button = target.closest(MENU_BUTTON);
    if (button !== null && this.root.contains(button)) {
      if (this.open?.owner === button) {
        this.closeMenu("button");
      } else {
        if (this.barOf(button) !== null && !this.barOf(button).contains(this.document.activeElement)) {
          this.rememberFocus();
        }
        this.openMenu(button, "first");
      }
      return;
    }
    const item = target.closest(ITEM);
    if (item !== null && !this.choosing && this.open?.menu.contains(item)) {
      if (isDisabled(item)) {
        event.preventDefault();
        event.stopPropagation();
        return;
      }
      const inBar = this.barOf(this.open.owner) !== null;
      this.closeMenu(inBar ? "return" : "button");
    }
  }
  pressed(event) {
    const open = this.open;
    if (open === null || !open.manual) {
      return;
    }
    const target = event.target;
    if (isElement2(target) && open.menu.contains(target)) {
      return;
    }
    this.closeMenu("button");
  }
  rememberFocus() {
    const active = this.document.activeElement;
    this.returnFocus = isFocusable(active) && active !== this.document.body ? active : null;
  }
  focusin(event) {
    const target = event.target;
    if (!this.inRoot(target)) {
      return;
    }
    const bar = this.barOf(target);
    const from = event.relatedTarget;
    if (bar !== null && !(isElement2(from) && bar.contains(from)) && this.open === null) {
      if (isFocusable(from) && from.closest('[role="menu"]') === null) {
        this.returnFocus = from;
      }
    }
  }
  pointerover(event) {
    const open = this.open;
    if (open === null || !this.inRoot(event.target)) {
      return;
    }
    const button = event.target.closest(MENU_BUTTON);
    const bar = this.barOf(open.owner);
    if (button !== null && button !== open.owner && bar !== null && this.barOf(button) === bar) {
      this.openMenu(button, "none");
    }
  }
  toggled(event) {
    const open = this.open;
    if (open !== null && event.target === open.menu && event.newState === "closed") {
      const active = this.document.activeElement;
      const focusInside = active === null || active === this.document.body || open.menu.contains(active);
      this.open = null;
      open.row?.removeAttribute("data-spar-context");
      if (open.owner.matches(MENU_BUTTON)) {
        open.owner.setAttribute("aria-expanded", "false");
      }
      if (focusInside) {
        open.owner.focus();
      }
    }
  }
  keyup(event) {
    if (event.key === "Alt" && this.altAlone) {
      this.altAlone = false;
      const bar = this.barWithKey("alt");
      if (bar !== null) {
        event.preventDefault();
        this.toggleBarFocus(bar);
      }
    }
  }
  /** The menu bar whose `aria-keyshortcuts` names `key`. */
  barWithKey(key) {
    for (const bar of this.root.querySelectorAll('[role="menubar"]')) {
      if (keyShortcuts(bar).includes(key)) {
        return bar;
      }
    }
    return null;
  }
  /** Moves the focus into the menu bar, or back out of it when it's there. */
  toggleBarFocus(bar) {
    if (bar.contains(this.document.activeElement)) {
      this.closeMenu("none");
      const target = this.returnFocus;
      this.returnFocus = null;
      target?.focus();
      return;
    }
    this.rememberFocus();
    this.barButtons(bar)[0]?.focus();
  }
  keydown(event) {
    this.altAlone = event.key === "Alt" && !event.ctrlKey && !event.metaKey && !event.shiftKey;
    const shown = this.open;
    if (event.key === "Escape" && shown !== null && shown.manual && !(isElement2(event.target) && shown.menu.contains(event.target))) {
      event.preventDefault();
      this.closeMenu("button");
      return;
    }
    if (!this.documentKeys && !this.inRoot(event.target)) {
      return;
    }
    if (event.key === "F10" && !event.altKey && !event.ctrlKey && !event.metaKey && !event.shiftKey) {
      const bar = this.barWithKey("f10");
      if (bar !== null) {
        event.preventDefault();
        this.toggleBarFocus(bar);
        return;
      }
    }
    if (event.altKey && !event.ctrlKey && !event.metaKey && event.key.length === 1) {
      const shortcut = `alt+${event.key.toLowerCase()}`;
      for (const button2 of this.root.querySelectorAll(MENU_BUTTON)) {
        if (keyShortcuts(button2).includes(shortcut)) {
          event.preventDefault();
          event.stopPropagation();
          if (this.barOf(button2) !== null && !this.barOf(button2).contains(this.document.activeElement)) {
            this.rememberFocus();
          }
          this.openMenu(button2, "first");
          return;
        }
      }
    }
    const target = event.target;
    if (!isElement2(target)) {
      return;
    }
    const open = this.open;
    if (open !== null && open.menu.contains(target)) {
      this.menuKey(event, open);
      return;
    }
    const button = target.closest(MENU_BUTTON);
    if (button !== null && button !== void 0 && this.root.contains(button)) {
      this.buttonKey(event, button);
    }
  }
  /** A key on a menu's button, or on a menu bar's. */
  buttonKey(event, button) {
    const bar = this.barOf(button);
    switch (event.key) {
      case "Enter":
      case " ":
      case "ArrowDown":
        event.preventDefault();
        this.openMenu(button, "first");
        return;
      case "ArrowUp":
        event.preventDefault();
        this.openMenu(button, "last");
        return;
      case "Escape":
        if (bar !== null && this.returnFocus !== null) {
          event.preventDefault();
          this.toggleBarFocus(bar);
        }
        return;
    }
    if (bar !== null) {
      const buttons = this.barButtons(bar);
      const index = buttons.indexOf(button);
      const next = (offset) => buttons[(index + offset + buttons.length) % buttons.length];
      const move = { ArrowRight: next(1), ArrowLeft: next(-1), Home: buttons[0], End: buttons.at(-1) }[event.key];
      if (move !== void 0) {
        event.preventDefault();
        move.focus();
      }
    }
  }
  /** A key inside an open menu. */
  menuKey(event, open) {
    const items = enabledItems(open.menu);
    const current = items.indexOf(this.document.activeElement);
    const focusAt = (index) => items[(index + items.length) % items.length]?.focus();
    switch (event.key) {
      case "ArrowDown":
        event.preventDefault();
        focusAt(current + 1);
        return;
      case "ArrowUp":
        event.preventDefault();
        focusAt(current < 0 ? -1 : current - 1);
        return;
      case "Home":
        event.preventDefault();
        focusAt(0);
        return;
      case "End":
        event.preventDefault();
        focusAt(-1);
        return;
      case "Enter":
      case " ": {
        event.preventDefault();
        const item = this.document.activeElement?.closest(ITEM);
        if (item !== null && item !== void 0 && open.menu.contains(item)) {
          this.choose(item);
        }
        return;
      }
      case "Escape":
        event.preventDefault();
        event.stopPropagation();
        this.closeMenu("button");
        return;
      case "Tab":
        this.closeMenu("none");
        return;
      case "ArrowLeft":
      case "ArrowRight": {
        const bar = this.barOf(open.owner);
        if (bar === null) {
          return;
        }
        event.preventDefault();
        const buttons = this.barButtons(bar);
        const index = buttons.indexOf(open.owner);
        const next = buttons[(index + (event.key === "ArrowRight" ? 1 : -1) + buttons.length) % buttons.length];
        if (next !== void 0) {
          this.openMenu(next, "first");
        }
        return;
      }
    }
    if (event.key.length === 1 && !event.ctrlKey && !event.metaKey && !event.altKey) {
      const letter = event.key.toLowerCase();
      const start2 = current + 1;
      for (let offset = 0; offset < items.length; offset++) {
        const item = items[(start2 + offset) % items.length];
        if (item?.textContent?.trim().toLowerCase().startsWith(letter)) {
          event.preventDefault();
          item.focus();
          return;
        }
      }
    }
  }
};

// src/held-reports.ts
var HeldReports = class {
  /** The elements with a report held, and what sends it. */
  pending = /* @__PURE__ */ new Map();
  /** When each element's last report went out, on the clock of the module that asked. */
  lastReport = /* @__PURE__ */ new WeakMap();
  /** Holds a report for an element, replacing one it had. */
  hold(element, send) {
    this.pending.set(element, send);
  }
  /** Whether a report is held for the element, so Swift's answers to it are dropped. */
  holds(element) {
    return this.pending.has(element);
  }
  /** The elements with a report held, in the order they were first held. */
  elements() {
    return [...this.pending.keys()];
  }
  /** When the element's last report went out, or minus infinity if none has. */
  lastSent(element) {
    return this.lastReport.get(element) ?? Number.NEGATIVE_INFINITY;
  }
  /** Sends the element's held report now, noting the time. A report for a departed element is dropped. */
  flush(element, now) {
    const send = this.pending.get(element);
    if (send === void 0) {
      return;
    }
    this.pending.delete(element);
    this.lastReport.set(element, now);
    if (isLive(element)) {
      send();
    }
  }
  /** Sends every held report. */
  flushAll(now) {
    for (const element of this.elements()) {
      this.flush(element, now);
    }
  }
  /** Forgets the element's held report without sending it. */
  drop(element) {
    this.pending.delete(element);
  }
};
function isLive(element) {
  return element.isConnected !== false;
}

// src/searchfields.ts
function pageClock() {
  return {
    now: () => typeof performance === "object" ? performance.now() : Date.now(),
    setTimer: (callback, milliseconds) => setTimeout(callback, milliseconds),
    clearTimer: (handle) => clearTimeout(handle)
  };
}
function isElement3(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
function hasClass(element, name) {
  return (element.getAttribute("class") ?? "").split(" ").includes(name);
}
function withClass(start2, name) {
  for (let at = start2; at !== null && at !== void 0; at = at.parentNode) {
    if (isElement3(at) && hasClass(at, name)) {
      return at;
    }
  }
  return null;
}
var SearchFields = class {
  root;
  document;
  clock;
  held;
  /** The timer that sends each element's held report. */
  timers = /* @__PURE__ */ new Map();
  listeners = [];
  constructor(root, held, clock) {
    this.root = root;
    this.document = root.ownerDocument;
    this.held = held;
    this.clock = clock ?? pageClock();
    this.listen(root, "keydown", (event) => this.keydown(event));
    this.listen(root, "click", (event) => this.clicked(event));
    this.listen(root, "blur", (event) => this.blurred(event));
    this.listen(this.document, "visibilitychange", () => this.hidden());
  }
  /** Removes every listener and drops held reports, as the session closes. */
  close() {
    for (const [target, type, listener] of this.listeners) {
      target.removeEventListener(type, listener, true);
    }
    this.listeners.length = 0;
    for (const [element, timer] of this.timers) {
      this.clock.clearTimer(timer);
      this.held.drop(element);
    }
    this.timers.clear();
  }
  listen(target, type, listener) {
    target.addEventListener(type, listener, true);
    this.listeners.push([target, type, listener]);
  }
  /** Whether an element is a search field's input, which this module looks after. */
  isSearch(element) {
    return isElement3(element) && element.localName === "input" && element.getAttribute("type") === "search" && hasClass(element, "spar-search-input");
  }
  /** The quiet time a field's reports wait for, in milliseconds; zero sends them at once. */
  debounce(element) {
    const text = element.getAttribute("data-spar-debounce");
    const value = text === null || text === "" ? Number.NaN : Number(text);
    return Number.isFinite(value) && value > 0 ? value : 0;
  }
  /**
   * Notes an `input` event on a search field: `send`, which reports the field's text as it is
   * when called, is held until the field has been quiet for its debounce time.
   */
  report(element, send) {
    this.held.hold(element, send);
    const earlier = this.timers.get(element);
    if (earlier !== void 0) {
      this.clock.clearTimer(earlier);
    }
    this.timers.set(
      element,
      this.clock.setTimer(() => {
        this.timers.delete(element);
        this.held.flush(element, this.clock.now());
      }, this.debounce(element))
    );
  }
  /** Sends the element's held report now. */
  flush(element) {
    const timer = this.timers.get(element);
    if (timer !== void 0) {
      this.clock.clearTimer(timer);
      this.timers.delete(element);
    }
    this.held.flush(element, this.clock.now());
  }
  /** Sends every held report of a search field now. */
  flushAll() {
    for (const element of [...this.timers.keys()]) {
      this.flush(element);
    }
  }
  target(event) {
    const target = event.target;
    return this.isSearch(target) && this.root.contains(target) ? target : null;
  }
  keydown(event) {
    const element = this.target(event);
    if (element === null || event.isComposing || event.defaultPrevented) {
      return;
    }
    if (event.key === "Enter") {
      this.flush(element);
      element.dispatchEvent(new CustomEvent("spar-submit", { detail: element.value }));
      event.preventDefault();
    } else if (event.key === "Escape" && element.value !== "") {
      event.preventDefault();
      event.stopPropagation();
      this.clear(element);
    }
  }
  clicked(event) {
    const button = withClass(event.target, "spar-search-clear");
    if (button === null || !this.root.contains(button)) {
      return;
    }
    const field = [...button.parentNode?.childNodes ?? []].find((node) => this.isSearch(node));
    if (field !== void 0) {
      this.clear(field);
    }
  }
  /** Empties a field as the user's select-all and Delete would, and keeps the focus in it. */
  clear(element) {
    element.value = "";
    element.dispatchEvent(new Event("input", { bubbles: true }));
    element.focus();
  }
  blurred(event) {
    const element = this.target(event);
    if (element !== null) {
      this.flush(element);
    }
  }
  hidden() {
    if (this.document.visibilityState === "hidden") {
      this.flushAll();
    }
  }
};

// src/sliders.ts
var MIN_REPORT_INTERVAL = 16;
var FRAME_BACKSTOP = 100;
var MOVING_KEYS = /* @__PURE__ */ new Set(["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown", "Home", "End", "PageUp", "PageDown"]);
function isElement4(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
function pageClock2(document2) {
  const view = document2.defaultView;
  const now = () => typeof performance === "object" ? performance.now() : Date.now();
  if (view !== null && typeof view.requestAnimationFrame === "function") {
    const waiting = /* @__PURE__ */ new Map();
    let next = 1;
    return {
      now,
      requestFrame: (callback) => {
        const handle = next++;
        const run = () => {
          const entry = waiting.get(handle);
          if (entry === void 0) {
            return;
          }
          waiting.delete(handle);
          view.cancelAnimationFrame(entry.frame);
          clearTimeout(entry.timer);
          callback();
        };
        waiting.set(handle, {
          frame: view.requestAnimationFrame(run),
          timer: setTimeout(run, FRAME_BACKSTOP)
        });
        return handle;
      },
      cancelFrame: (handle) => {
        const entry = waiting.get(handle);
        if (entry !== void 0) {
          waiting.delete(handle);
          view.cancelAnimationFrame(entry.frame);
          clearTimeout(entry.timer);
        }
      }
    };
  }
  return {
    now,
    requestFrame: (callback) => setTimeout(callback, MIN_REPORT_INTERVAL),
    cancelFrame: (handle) => clearTimeout(handle)
  };
}
var Sliders = class {
  root;
  document;
  clock;
  /** The reports held, which may include other controls' as well as range inputs'. */
  held;
  /** The editing sessions that are open, and what began each. */
  sessions = /* @__PURE__ */ new Map();
  frame;
  listeners = [];
  constructor(root, clock, held) {
    this.root = root;
    this.held = held ?? new HeldReports();
    this.document = root.ownerDocument;
    this.clock = clock ?? pageClock2(this.document);
    this.listen(root, "pointerdown", (event) => this.pointerdown(event));
    this.listen(root, "keydown", (event) => this.keydown(event));
    this.listen(root, "keyup", (event) => this.keyup(event));
    this.listen(root, "change", (event) => this.changed(event));
    this.listen(root, "blur", (event) => this.blurred(event));
    this.listen(root, "lostpointercapture", (event) => this.lostCapture(event));
    this.listen(this.document, "pointerup", () => this.endPointerSessions());
    this.listen(this.document, "pointercancel", () => this.endPointerSessions());
    this.listen(this.document, "visibilitychange", () => this.hidden());
  }
  /** Removes every listener and drops held reports, as the session closes. */
  close() {
    for (const [target, type, listener] of this.listeners) {
      target.removeEventListener(type, listener, true);
    }
    this.listeners.length = 0;
    if (this.frame !== void 0) {
      this.clock.cancelFrame(this.frame);
      this.frame = void 0;
    }
    for (const element of this.pendingRanges()) {
      this.held.drop(element);
    }
    this.sessions.clear();
  }
  listen(target, type, listener) {
    target.addEventListener(type, listener, true);
    this.listeners.push([target, type, listener]);
  }
  /** Whether an element is a range input, which this module looks after. */
  isRange(element) {
    return isElement4(element) && element.localName === "input" && element.getAttribute("type") === "range";
  }
  /** Whether a report is held for the element, so Swift's answers to it are dropped. */
  holds(element) {
    return this.held.holds(element);
  }
  /**
   * Notes an `input` event on a range input: the fill follows at once, and `send`, which
   * reports the element's value as it is when called, is held for the next frame.
   */
  report(element, send) {
    this.sync(element);
    if (!this.sessions.has(element)) {
      this.begin(element, "other");
    }
    this.held.hold(element, send);
    this.schedule();
  }
  /** Brings the element's fill in step with its value, bounds and step. */
  sync(element) {
    if (!this.isRange(element)) {
      return;
    }
    const number = (text, fallback) => {
      const value2 = text === null || text === "" ? Number.NaN : Number(text);
      return Number.isFinite(value2) ? value2 : fallback;
    };
    const minimum = number(element.getAttribute("min"), 0);
    const maximum = number(element.getAttribute("max"), 100);
    const value = number(element.value, minimum);
    const fraction = maximum > minimum ? Math.min(1, Math.max(0, (value - minimum) / (maximum - minimum))) : 0;
    element.style.setProperty("--spar-slider-fill", String(Math.round(fraction * 1e5) / 1e3));
  }
  // MARK: Reports
  /** The range inputs with a report held. */
  pendingRanges() {
    return this.held.elements().filter((element) => this.isRange(element));
  }
  schedule() {
    if (this.frame === void 0 && this.pendingRanges().length > 0) {
      this.frame = this.clock.requestFrame(() => this.frameArrived());
    }
  }
  frameArrived() {
    this.frame = void 0;
    const now = this.clock.now();
    for (const element of this.pendingRanges()) {
      if (!isLive(element)) {
        this.held.drop(element);
      } else if (now - this.held.lastSent(element) >= MIN_REPORT_INTERVAL) {
        this.held.flush(element, now);
      }
    }
    this.schedule();
  }
  /** Sends the held report for an element now. */
  flush(element) {
    this.held.flush(element, this.clock.now());
  }
  flushAll() {
    for (const element of this.pendingRanges()) {
      this.flush(element);
    }
  }
  hidden() {
    if (this.document.visibilityState === "hidden") {
      this.flushAll();
    }
  }
  // MARK: Editing
  begin(element, source) {
    this.sessions.set(element, source);
    this.announce(element, "begin");
  }
  /** Ends the element's editing session, after the held report goes out. */
  end(element) {
    if (!this.sessions.has(element)) {
      return;
    }
    this.flush(element);
    this.sessions.delete(element);
    this.announce(element, "end");
  }
  announce(element, detail) {
    element.dispatchEvent(new CustomEvent("spar-editing", { detail }));
  }
  target(event) {
    const target = event.target;
    return this.isRange(target) && this.root.contains(target) ? target : null;
  }
  pointerdown(event) {
    const element = this.target(event);
    if (element !== null && (event.button ?? 0) === 0 && !this.sessions.has(element)) {
      this.begin(element, "pointer");
    }
  }
  keydown(event) {
    const element = this.target(event);
    if (element !== null && MOVING_KEYS.has(event.key) && !event.altKey && !event.ctrlKey && !event.metaKey && !this.sessions.has(element)) {
      this.begin(element, "key");
    }
  }
  keyup(event) {
    const element = this.target(event);
    if (element !== null && this.sessions.get(element) === "key") {
      this.end(element);
    }
  }
  changed(event) {
    const element = this.target(event);
    if (element === null) {
      return;
    }
    this.flush(element);
    if (this.sessions.get(element) !== "key") {
      this.end(element);
    }
  }
  blurred(event) {
    const element = this.target(event);
    if (element !== null) {
      this.end(element);
    }
  }
  lostCapture(event) {
    const element = this.target(event);
    if (element !== null && this.sessions.get(element) === "pointer") {
      this.end(element);
    }
  }
  endPointerSessions() {
    for (const [element, source] of [...this.sessions]) {
      if (source === "pointer") {
        this.end(element);
      }
    }
  }
};

// src/texteditors.ts
var EDITOR = "spar-texteditor";
function supportsFieldSizing(document2) {
  const css = document2.defaultView?.CSS;
  return typeof css?.supports === "function" && css.supports("field-sizing", "content");
}
var TextEditors = class {
  root;
  native;
  observer;
  /** The width each observed editor had when it was last sized. */
  widths = /* @__PURE__ */ new WeakMap();
  listener = (event) => {
    const target = event.target;
    if (this.isEditor(target)) {
      this.resize(target);
    }
  };
  /**
   * @param native Whether the engine sizes the editors itself; by default, whether it says it
   *   supports `field-sizing: content`.
   */
  constructor(root, native) {
    this.root = root;
    this.native = native ?? supportsFieldSizing(root.ownerDocument);
    if (!this.native) {
      root.addEventListener("input", this.listener, true);
    }
  }
  close() {
    this.root.removeEventListener("input", this.listener, true);
    this.observer?.disconnect();
    this.observer = void 0;
  }
  /** Whether the module is the one sizing the editors. */
  get sizesEditors() {
    return !this.native;
  }
  isEditor(element) {
    return element?.localName === "textarea" && element.classList.contains(EDITOR);
  }
  /**
   * Sizes an editor after Swift set its value, and watches its width from now on. Anything
   * that is not a textarea is ignored.
   */
  sync(element) {
    if (this.native || element.localName !== "textarea") {
      return;
    }
    if (this.observer === void 0) {
      const Observer = this.root.ownerDocument.defaultView?.ResizeObserver;
      if (Observer !== void 0) {
        this.observer = new Observer((entries) => this.widthsChanged(entries));
      }
    }
    this.observer?.observe(element);
    if (this.isEditor(element)) {
      this.resize(element);
    }
  }
  widthsChanged(entries) {
    for (const entry of entries) {
      const target = entry.target;
      const width = entry.target.clientWidth;
      if (this.isEditor(target) && this.widths.get(target) !== width) {
        this.resize(target);
      }
    }
  }
  /** Makes the editor as tall as its text; the stylesheet's limits clamp the result. */
  resize(editor) {
    const scroll = editor.scrollTop;
    editor.style.height = "auto";
    const borders = editor.offsetHeight - editor.clientHeight;
    editor.style.height = `${editor.scrollHeight + borders}px`;
    editor.scrollTop = scroll;
    this.widths.set(editor, editor.clientWidth);
  }
};

// src/popovers.ts
var DEFAULT_GAP = 8;
var DEFAULT_ARROW = 8;
var EDGE_MARGIN2 = 8;
var SWALLOW_MILLISECONDS = 500;
var FOCUSABLE = '[autofocus], button:not([disabled]), input:not([disabled]):not([type="hidden"]), textarea:not([disabled]), select:not([disabled]), a[href], [tabindex]:not([tabindex="-1"]), [contenteditable]:not([contenteditable="false"])';
function isElement5(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
var Popovers = class {
  root;
  document;
  now;
  open = /* @__PURE__ */ new Map();
  armed = null;
  listeners = [];
  /** @param now The clock, for the swallow window; a parameter so tests can move it. */
  constructor(root, now = () => Date.now()) {
    this.root = root;
    this.document = root.ownerDocument;
    this.now = now;
    this.listen(root, "toggle", (event) => this.toggled(event), true);
    this.listen(root, "click", (event) => this.clicked(event), true);
    this.listen(this.document, "pointerdown", (event) => this.pressed(event), true);
    this.listen(this.document, "pointerup", () => this.released(), true);
    this.listen(this.document, "pointercancel", () => this.armed = null, true);
    this.listen(this.document, "scroll", (event) => this.scrolled(event), true);
    const view = this.document.defaultView;
    if (view !== null && view !== void 0) {
      this.listen(view, "resize", () => this.placeAll(), false);
    }
  }
  /** Closes every popover and removes every listener, as the session closes. */
  close() {
    for (const entry of [...this.open.values()]) {
      this.finish(entry);
      this.hideElement(entry.popover);
    }
    this.open.clear();
    for (const [target, type, listener, capture] of this.listeners) {
      target.removeEventListener(type, listener, capture);
    }
    this.listeners.length = 0;
    this.armed = null;
  }
  listen(target, type, listener, capture) {
    target.addEventListener(type, listener, capture);
    this.listeners.push([target, type, listener, capture]);
  }
  // MARK: Calls from Swift
  /**
   * Opens a popover, places it, and moves the focus into it. `opener` is what had the focus, or
   * was clicked, which gets it back when the popover closes. A popover that is open stays as it
   * is.
   */
  show(popover, opener) {
    if (!popover.isConnected || this.open.has(popover)) {
      return;
    }
    const previous = popover.previousElementSibling;
    const anchor = isElement5(previous) ? previous : null;
    try {
      popover.showPopover?.();
    } catch {
      return;
    }
    const entry = { popover, anchor, opener, observer: null };
    this.open.set(popover, entry);
    if (anchor !== null && !this.isRendered(anchor)) {
      this.dismiss(entry);
      return;
    }
    this.place(entry);
    this.watch(entry);
    const first = popover.querySelector(FOCUSABLE) ?? popover;
    first.focus({ preventScroll: true });
  }
  /** Closes a popover Swift is done with, and gives the focus back. It does not send `spar-dismiss`. */
  hide(popover) {
    const entry = this.open.get(popover);
    if (entry === void 0) {
      return;
    }
    this.finish(entry);
    this.hideElement(popover);
    this.restoreFocus(entry);
  }
  // MARK: Closing
  /** The page closed the popover: a click outside it, Escape, or another popover opening. */
  toggled(event) {
    const entry = this.open.get(event.target);
    if (entry !== void 0 && event.newState === "closed") {
      this.finish(entry);
      this.restoreFocus(entry);
      this.send(entry.popover);
    }
  }
  /** Closes a popover whose anchor is gone, and tells Swift, as for any dismissal. */
  dismiss(entry) {
    this.finish(entry);
    this.hideElement(entry.popover);
    this.restoreFocus(entry);
    this.send(entry.popover);
  }
  /** Forgets an open popover, so its own closing is not taken for a dismissal. */
  finish(entry) {
    this.open.delete(entry.popover);
    entry.observer?.disconnect();
    entry.observer = null;
  }
  hideElement(popover) {
    try {
      if (popover.matches(":popover-open")) {
        popover.hidePopover?.();
      }
    } catch {
    }
  }
  /** Gives the focus to the opener, unless it moved somewhere else. */
  restoreFocus(entry) {
    const active = this.document.activeElement;
    const lost = active === null || active === this.document.body || entry.popover.contains(active);
    const opener = entry.opener;
    if (lost && opener !== null && opener.isConnected && typeof opener.focus === "function") {
      opener.focus();
    }
  }
  send(popover) {
    const View = this.document.defaultView;
    const Custom = View?.CustomEvent ?? CustomEvent;
    popover.dispatchEvent(new Custom("spar-dismiss"));
  }
  // MARK: The click on the anchor
  /**
   * A press on the anchor of an open popover light-dismisses it when released, and the click
   * that follows would reach a button that opens the popover. That click is swallowed.
   */
  pressed(event) {
    this.armed = null;
    const target = event.target;
    if (!isElement5(target)) {
      return;
    }
    for (const entry of this.open.values()) {
      if (entry.anchor?.contains(target) === true && !entry.popover.contains(target)) {
        this.armed = { anchor: entry.anchor, until: Number.POSITIVE_INFINITY };
        return;
      }
    }
  }
  released() {
    if (this.armed !== null) {
      this.armed.until = this.now() + SWALLOW_MILLISECONDS;
    }
  }
  clicked(event) {
    const armed = this.armed;
    this.armed = null;
    if (armed !== null && isElement5(event.target) && armed.anchor.contains(event.target) && this.now() <= armed.until) {
      event.preventDefault();
      event.stopPropagation();
    }
  }
  // MARK: Placement
  isRendered(element) {
    return element.getClientRects().length > 0;
  }
  /** A length custom property of the popover, in pixels. */
  token(popover, name, fallback) {
    const view = this.document.defaultView;
    const text = view?.getComputedStyle?.(popover).getPropertyValue(name) ?? "";
    const value = /^\s*(-?\d*\.?\d+)(px)?\s*$/.exec(text);
    return value === null ? fallback : Number(value[1]);
  }
  /** The side an edge names, as the screen has it: leading and trailing follow the text direction. */
  sideOf(popover, anchor) {
    const edge = popover.getAttribute("data-spar-edge");
    if (edge === "top" || edge === "bottom" || edge === "left" || edge === "right") {
      return edge;
    }
    if (edge === "leading" || edge === "trailing") {
      const rtl = this.document.defaultView?.getComputedStyle?.(anchor).direction === "rtl";
      return edge === "leading" !== rtl ? "left" : "right";
    }
    return "bottom";
  }
  placeAll() {
    for (const entry of [...this.open.values()]) {
      this.place(entry);
    }
  }
  place(entry) {
    const { popover, anchor } = entry;
    if (anchor === null) {
      return;
    }
    if (!this.isRendered(anchor)) {
      this.dismiss(entry);
      return;
    }
    const view = this.document.defaultView;
    const size = { width: view?.innerWidth ?? 0, height: view?.innerHeight ?? 0 };
    const arrow = this.token(popover, "--spar-popover-arrow-size", DEFAULT_ARROW);
    const gap = this.token(popover, "--spar-popover-offset", DEFAULT_GAP);
    const box = popover.getBoundingClientRect();
    const anchorRect = anchor.getBoundingClientRect();
    const placement = placeBeside(anchorRect, { width: box.width, height: box.height }, size, this.sideOf(popover, anchor), {
      gap,
      margin: EDGE_MARGIN2,
      arrowInset: 2 * arrow
    });
    popover.style.left = `${placement.left}px`;
    popover.style.top = `${placement.top}px`;
    popover.setAttribute("data-spar-side", placement.side);
    popover.style.setProperty("--spar-popover-arrow-offset", `${placement.arrow}px`);
  }
  /** Follows the size of the popover and of its anchor. */
  watch(entry) {
    const View = this.document.defaultView;
    if (View?.ResizeObserver === void 0 || entry.anchor === null) {
      return;
    }
    const observer = new View.ResizeObserver(() => this.place(entry));
    observer.observe(entry.popover);
    observer.observe(entry.anchor);
    entry.observer = observer;
  }
  scrolled(event) {
    const target = event.target;
    for (const entry of [...this.open.values()]) {
      if (target === this.document || isElement5(target) && entry.anchor !== null && target.contains(entry.anchor)) {
        this.place(entry);
      }
    }
  }
};

// src/windowing.ts
function visibleRows(scrollTop, viewportHeight, rowHeight, headerHeight = 0) {
  const first = Math.floor(scrollTop / rowHeight);
  const end = Math.ceil((scrollTop + viewportHeight - headerHeight) / rowHeight);
  return { first, end: Math.max(first + 1, end) };
}
function nextRange(visible, rendered, lastReported) {
  const { first, end, count } = rendered;
  const margin = Math.max(10, visible.end - visible.first);
  const wanted = {
    first: Math.max(0, visible.first - margin),
    end: Math.min(count, visible.end + margin)
  };
  const nearTop = first > 0 && visible.first < first + margin / 2;
  const nearBottom = end < count && visible.end > end - margin / 2;
  const outside = first > Math.min(visible.first, Math.max(0, count - 1)) || end < Math.min(visible.end, count);
  const tooMany = end - first > wanted.end - wanted.first + margin;
  if (!nearTop && !nearBottom && !outside && !tooMany) {
    return void 0;
  }
  if (rangeKey(wanted) === lastReported || wanted.first === first && wanted.end === end) {
    return void 0;
  }
  return wanted;
}
function rangeKey(range) {
  return `${range.first},${range.end}`;
}
function revealScrollTop(top, rowHeight, scrollTop, viewportHeight) {
  if (top < scrollTop) {
    return top;
  }
  if (top + rowHeight > scrollTop + viewportHeight) {
    return top + rowHeight - viewportHeight;
  }
  return scrollTop;
}

// src/selection.ts
function clickMode(event, multiple) {
  if (!multiple) {
    return "replace";
  }
  return event.metaKey || event.ctrlKey ? "toggle" : event.shiftKey ? "extend" : "replace";
}
function moveMode(shift, multiple) {
  return multiple ? shift ? "extend" : void 0 : "replace";
}
function spaceMode(multiple) {
  return multiple ? "toggle" : "replace";
}
function requestSelect(row, mode) {
  if (row.hasAttribute("aria-selected")) {
    row.dispatchEvent(new CustomEvent("spar-select", { detail: mode }));
  }
}
function holdTextSelection(event, row) {
  if (event.shiftKey) {
    event.preventDefault();
    row?.focus({ preventScroll: true });
  }
}

// src/lists.ts
var LIST = ".spar-list";
var ROW = ".spar-list-row";
var BODY = ".spar-list-body";
var WINDOWED = "spar-list-windowed";
var TYPE_AHEAD_MILLISECONDS = 700;
function pageClock3() {
  return {
    setTimer: (callback, milliseconds) => setTimeout(callback, milliseconds),
    clearTimer: (handle) => clearTimeout(handle)
  };
}
function listTarget(key, from, count, page) {
  if (count <= 0) {
    return void 0;
  }
  let target;
  switch (key) {
    case "ArrowUp":
      target = from - 1;
      break;
    case "ArrowDown":
      target = from + 1;
      break;
    case "PageUp":
      target = from - Math.max(1, page);
      break;
    case "PageDown":
      target = from + Math.max(1, page);
      break;
    case "Home":
      target = 0;
      break;
    case "End":
      target = count - 1;
      break;
    default:
      return void 0;
  }
  return Math.min(Math.max(target, 0), count - 1);
}
function typeAheadTarget(texts, from, typed) {
  const prefix = typed.toLowerCase();
  const count = texts.length;
  if (prefix === "" || count === 0) {
    return void 0;
  }
  const start2 = typed.length === 1 ? from + 1 : from;
  for (let offset = 0; offset < count; offset++) {
    const index = ((start2 + offset) % count + count) % count;
    if ((texts[index] ?? "").trim().toLowerCase().startsWith(prefix)) {
      return index;
    }
  }
  return void 0;
}
function tabStopIndex(selected, active) {
  if (active >= 0 && active < selected.length) {
    return active;
  }
  const first = selected.indexOf(true);
  return first >= 0 ? first : 0;
}
function isElement6(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
function hasClass2(element, name) {
  return (element.getAttribute("class") ?? "").split(" ").includes(name);
}
function numberAttribute(element, name) {
  const value = Number(element.getAttribute(name));
  return Number.isFinite(value) ? value : 0;
}
function isSelectable(list) {
  return list.getAttribute("role") === "listbox";
}
var Lists = class {
  root;
  clock;
  listeners = [];
  observer;
  /** The row each list had the focus on last, which takes the Tab stop. */
  active = /* @__PURE__ */ new WeakMap();
  /** The letters typed so far, and the timer that forgets them. */
  typed = "";
  typedTimer;
  /** The lists whose rows changed since their tab stops were set. */
  changed = /* @__PURE__ */ new Set();
  /** The range each windowed list last asked for. */
  lastReported = /* @__PURE__ */ new WeakMap();
  /** The windowed lists that wait for a frame to check their range. */
  checking = /* @__PURE__ */ new Set();
  /** The windowed lists whose size is watched. */
  watched = /* @__PURE__ */ new WeakSet();
  resizeObserver;
  /** A row to focus, and select, once Swift renders it. */
  pending;
  constructor(root, clock) {
    this.root = root;
    this.clock = clock ?? pageClock3();
    this.listen(root, "keydown", (event) => this.keydown(event));
    this.listen(root, "click", (event) => this.clicked(event));
    this.listen(root, "mousedown", (event) => this.pressed(event));
    this.listen(root, "focusin", (event) => this.focused(event));
    this.listen(root, "scroll", (event) => this.scrolled(event));
    const Observer = root.ownerDocument.defaultView?.MutationObserver;
    if (Observer !== void 0) {
      this.observer = new Observer((records) => this.mutated(records));
      this.observer.observe(root, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ["aria-selected", "data-spar-first", "data-spar-end", "data-spar-count"]
      });
    }
  }
  /** Removes every listener and stops watching, as the session closes. */
  close() {
    for (const [target, type, listener] of this.listeners) {
      target.removeEventListener(type, listener, true);
    }
    this.listeners.length = 0;
    this.observer?.disconnect();
    this.observer = void 0;
    this.resizeObserver?.disconnect();
    this.resizeObserver = void 0;
    this.checking.clear();
    this.pending = void 0;
    if (this.typedTimer !== void 0) {
      this.clock.clearTimer(this.typedTimer);
      this.typedTimer = void 0;
    }
  }
  listen(target, type, listener) {
    target.addEventListener(type, listener, true);
    this.listeners.push([target, type, listener]);
  }
  // MARK: The rows
  /** The rows of a list, in order, leaving out those of a list inside one of its rows. */
  rows(list) {
    return [...list.querySelectorAll(ROW)].filter((row) => row.closest(LIST) === list);
  }
  /** The row and list of an event's target, when the list is selectable. */
  rowOf(target) {
    if (!isElement6(target)) {
      return void 0;
    }
    const row = target.closest(ROW);
    const list = row?.closest(LIST);
    if (row === null || row === void 0 || list === null || list === void 0 || !isSelectable(list)) {
      return void 0;
    }
    return { row, list };
  }
  /** The index of a row among all the rows: its place in a windowed list, else its order. */
  indexOf(row, rows) {
    const place = numberAttribute(row, "aria-posinset");
    return place > 0 ? place - 1 : rows.indexOf(row);
  }
  /** How many rows the list holds, rendered or not. */
  total(list, rows) {
    const body = list.querySelector(BODY);
    return body === null ? rows.length : numberAttribute(body, "data-spar-count");
  }
  /** The rendered row at an index among all the rows, if it is rendered. */
  rowAt(rows, index) {
    const first = rows[0];
    if (first === void 0 || !first.hasAttribute("aria-posinset")) {
      return rows[index];
    }
    return rows.find((row) => numberAttribute(row, "aria-posinset") - 1 === index);
  }
  isMultiple(list) {
    return list.getAttribute("aria-multiselectable") === "true";
  }
  // MARK: Tab stops
  mutated(records) {
    for (const record2 of records) {
      const target = record2.target;
      if (isElement6(target)) {
        const list = target.closest(LIST);
        if (list !== null) {
          this.changed.add(list);
        }
      }
      for (const node of record2.addedNodes) {
        if (isElement6(node)) {
          this.scan(node);
        }
      }
    }
    for (const list of this.changed) {
      this.updateTabStops(list);
      if (hasClass2(list, WINDOWED)) {
        this.watch(list);
        this.scheduleCheck(list);
      }
    }
    this.changed.clear();
    this.focusPending();
  }
  /** Marks the lists in or around a subtree as needing their tab stops set. */
  scan(node) {
    const around = node.closest(LIST);
    if (around !== null) {
      this.changed.add(around);
    }
    for (const list of node.querySelectorAll(LIST)) {
      this.changed.add(list);
    }
  }
  /** Gives one row of a selectable list the Tab stop and every other row none. */
  updateTabStops(list) {
    if (!isSelectable(list)) {
      return;
    }
    const rows = this.rows(list);
    if (rows.length === 0) {
      return;
    }
    const active = this.active.get(list);
    const stop = tabStopIndex(
      rows.map((row) => row.getAttribute("aria-selected") === "true"),
      active === void 0 ? -1 : rows.indexOf(active)
    );
    rows.forEach((row, index) => {
      const tabIndex = index === stop ? "0" : "-1";
      if (row.getAttribute("tabindex") !== tabIndex) {
        row.setAttribute("tabindex", tabIndex);
      }
    });
  }
  focused(event) {
    const found = this.rowOf(event.target);
    if (found === void 0) {
      return;
    }
    this.active.set(found.list, found.row);
    this.updateTabStops(found.list);
  }
  // MARK: Pointer
  pressed(event) {
    const found = this.rowOf(event.target);
    if (found !== void 0 && this.isMultiple(found.list)) {
      holdTextSelection(event, found.row);
    }
  }
  clicked(event) {
    const found = this.rowOf(event.target);
    if (found !== void 0) {
      requestSelect(found.row, clickMode(event, this.isMultiple(found.list)));
    }
  }
  // MARK: Keyboard
  keydown(event) {
    if (event.defaultPrevented || event.altKey) {
      return;
    }
    const found = this.rowOf(event.target);
    if (found === void 0 || found.row !== event.target) {
      return;
    }
    const { row, list } = found;
    const multiple = this.isMultiple(list);
    const control = event.ctrlKey || event.metaKey;
    if (control && event.key.toLowerCase() === "a") {
      if (multiple) {
        event.preventDefault();
        requestSelect(row, "all");
      }
      return;
    }
    if (event.key === " " && this.typed === "") {
      event.preventDefault();
      requestSelect(row, spaceMode(multiple));
      return;
    }
    const rows = this.rows(list);
    if (event.key.length === 1 && !control) {
      event.preventDefault();
      this.typeAhead(rows, rows.indexOf(row), event.key, multiple);
      return;
    }
    const from = this.indexOf(row, rows);
    const target = listTarget(event.key, from, this.total(list, rows), this.page(list, rows));
    if (target === void 0) {
      return;
    }
    event.preventDefault();
    this.moveTo(list, rows, from, target, event.shiftKey, multiple);
  }
  /** How many rows a screenful holds, less one so the row at the edge stays in view. */
  page(list, rows) {
    const rowHeight = rows[0]?.getBoundingClientRect().height ?? 0;
    const view = this.scroller(list)?.clientHeight ?? 0;
    return rowHeight > 0 ? Math.floor(view / rowHeight) - 1 : 1;
  }
  /** The nearest ancestor that scrolls, the list included. */
  scroller(list) {
    const view = list.ownerDocument.defaultView;
    for (let at = list; at !== null; at = at.parentElement) {
      const overflow = view?.getComputedStyle(at).overflowY;
      if ((overflow === "auto" || overflow === "scroll") && at.scrollHeight > at.clientHeight) {
        return at;
      }
    }
    return list.ownerDocument.documentElement;
  }
  /**
   * Moves the focus to the row at an index, and asks for the selection a move makes. A row that
   * is not rendered is scrolled to, and reached once Swift has rendered it.
   */
  moveTo(list, rows, from, target, shift, multiple) {
    const mode = target === from ? void 0 : moveMode(shift, multiple);
    const row = this.rowAt(rows, target);
    if (row !== void 0) {
      row.focus();
      this.select(row, mode);
      return;
    }
    if (!hasClass2(list, WINDOWED)) {
      return;
    }
    const height = this.rowHeight(list);
    list.scrollTop = revealScrollTop(target * height, height, list.scrollTop, list.clientHeight);
    this.pending = { list, index: target, mode };
    this.checkRange(list);
  }
  /** Focuses, and selects, the row a move scrolled to, once it is rendered. */
  focusPending() {
    if (this.pending === void 0) {
      return;
    }
    const { list, index, mode } = this.pending;
    const row = this.rowAt(this.rows(list), index);
    if (row !== void 0) {
      this.pending = void 0;
      row.focus({ preventScroll: true });
      this.select(row, mode);
    }
  }
  select(row, mode) {
    if (mode !== void 0) {
      requestSelect(row, mode);
    }
  }
  typeAhead(rows, from, letter, multiple) {
    this.typed += letter;
    if (this.typedTimer !== void 0) {
      this.clock.clearTimer(this.typedTimer);
    }
    this.typedTimer = this.clock.setTimer(() => {
      this.typed = "";
      this.typedTimer = void 0;
    }, TYPE_AHEAD_MILLISECONDS);
    const target = typeAheadTarget(
      rows.map((row) => row.textContent ?? ""),
      from,
      this.typed
    );
    if (target !== void 0) {
      const row = rows[target];
      if (row !== void 0) {
        row.focus();
        this.select(row, target === from ? void 0 : moveMode(false, multiple));
      }
    }
  }
  // MARK: Windowing
  /** The height of every row of a windowed list, from its token. */
  rowHeight(list) {
    const view = list.ownerDocument.defaultView;
    const value = parseFloat(view?.getComputedStyle(list).getPropertyValue("--spar-list-row-height") ?? "");
    return value > 0 ? value : 32;
  }
  scrolled(event) {
    const target = event.target;
    if (isElement6(target) && hasClass2(target, WINDOWED)) {
      this.scheduleCheck(target);
    }
  }
  /** Watches a windowed list's size, which changes the rows in view. */
  watch(list) {
    if (this.watched.has(list)) {
      return;
    }
    this.watched.add(list);
    const Observer = list.ownerDocument.defaultView?.ResizeObserver;
    if (Observer !== void 0) {
      this.resizeObserver ??= new Observer((entries) => {
        for (const entry of entries) {
          this.scheduleCheck(entry.target);
        }
      });
      this.resizeObserver.observe(list);
    }
  }
  scheduleCheck(list) {
    if (this.checking.has(list)) {
      return;
    }
    this.checking.add(list);
    const view = list.ownerDocument.defaultView;
    const run = () => {
      this.checking.delete(list);
      this.checkRange(list);
    };
    if (view === null || view === void 0) {
      queueMicrotask(run);
    } else {
      view.requestAnimationFrame(run);
    }
  }
  /** Asks Swift for a new range when the rows in view near the edge of the rows rendered. */
  checkRange(list) {
    const body = list.querySelector(BODY);
    if (body === null || !list.isConnected) {
      return;
    }
    const wanted = nextRange(
      visibleRows(list.scrollTop, list.clientHeight, this.rowHeight(list)),
      {
        first: numberAttribute(body, "data-spar-first"),
        end: numberAttribute(body, "data-spar-end"),
        count: numberAttribute(body, "data-spar-count")
      },
      this.lastReported.get(list) ?? ""
    );
    if (wanted === void 0) {
      return;
    }
    const detail = rangeKey(wanted);
    this.lastReported.set(list, detail);
    list.dispatchEvent(new CustomEvent("spar-range", { detail }));
  }
};

// src/contextmenus.ts
var EDITABLE = 'textarea, input:not([type="button"], [type="checkbox"], [type="radio"], [type="range"], [type="color"], [type="file"], [type="submit"], [type="reset"], [type="image"]), [contenteditable]:not([contenteditable="false"])';
var SWALLOW_MILLISECONDS2 = 500;
function isElement7(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
function isEditableText(target) {
  return isElement7(target) && target.closest(EDITABLE) !== null;
}
function menuOf2(anchor) {
  const last = anchor.lastElementChild;
  return last?.getAttribute("role") === "menu" ? last : null;
}
function isMenuKey(event) {
  if (event.key === "ContextMenu") {
    return !event.ctrlKey && !event.metaKey && !event.altKey;
  }
  return event.key === "F10" && event.shiftKey && !event.ctrlKey && !event.metaKey && !event.altKey;
}
var ContextMenus = class {
  root;
  document;
  menus;
  now;
  /** Until when a `contextmenu` event is the follow-up of a key press that opened a menu. */
  swallowUntil = 0;
  /** What had the focus when the pointer went down, before the press moved it. */
  focusBefore = null;
  listeners = [];
  /**
   * @param root The element whose anchors this opens.
   * @param menus Opens a menu below a rectangle.
   * @param now The clock, for the swallow window; a parameter so tests can move it.
   */
  constructor(root, menus, now = () => Date.now()) {
    this.root = root;
    this.document = root.ownerDocument;
    this.menus = menus;
    this.now = now;
    this.listen("contextmenu", (event) => this.contextMenu(event));
    this.listen("keydown", (event) => this.keyDown(event));
    this.listen("pointerdown", () => {
      this.swallowUntil = 0;
      this.focusBefore = this.document.activeElement;
    });
  }
  /** Removes every listener, as the session closes. */
  close() {
    for (const [target, type, listener] of this.listeners) {
      target.removeEventListener(type, listener, true);
    }
    this.listeners.length = 0;
  }
  listen(type, listener) {
    this.listenOn(this.root, type, listener);
  }
  listenOn(target, type, listener) {
    target.addEventListener(type, listener, true);
    this.listeners.push([target, type, listener]);
  }
  inRoot(target) {
    return isElement7(target) && this.root.contains(target);
  }
  contextMenu(event) {
    const target = event.target;
    if (!this.inRoot(target)) {
      return;
    }
    if (this.now() < this.swallowUntil) {
      this.swallowUntil = 0;
      event.preventDefault();
      return;
    }
    if (isEditableText(target)) {
      return;
    }
    if (target.closest('[role="menu"]') !== null) {
      event.preventDefault();
      return;
    }
    const anchor = target.closest("[data-spar-contextmenu]");
    if (anchor === null || !this.root.contains(anchor)) {
      return;
    }
    event.preventDefault();
    const menu = menuOf2(anchor);
    if (menu === null) {
      return;
    }
    const before = this.focusBefore;
    this.focusBefore = null;
    const owner = this.inRoot(before) && before !== this.document.body && typeof before.focus === "function" ? before : target;
    const anchorRect = pointRect(event.clientX, event.clientY);
    this.menus.openAt(owner, menu, anchorRect, "none");
  }
  keyDown(event) {
    if (!isMenuKey(event)) {
      return;
    }
    const active = this.document.activeElement;
    if (!this.inRoot(active) || active === this.document.body) {
      return;
    }
    if (isEditableText(active) || active.closest('[role="menu"]') !== null) {
      return;
    }
    const anchor = active.closest("[data-spar-contextmenu]");
    if (anchor === null || !this.root.contains(anchor)) {
      return;
    }
    const menu = menuOf2(anchor);
    if (menu === null) {
      return;
    }
    event.preventDefault();
    if (event.repeat) {
      return;
    }
    this.swallowUntil = this.now() + SWALLOW_MILLISECONDS2;
    const rect = active.getBoundingClientRect();
    this.menus.openAt(
      active,
      menu,
      { left: rect.left, top: rect.top, right: rect.right, bottom: rect.bottom },
      "first"
    );
  }
};

// src/radiogroups.ts
var GROUP = '[role="radiogroup"]';
var RADIO = '[role="radio"]';
function isUnavailable(radio) {
  return radio.getAttribute("aria-disabled") === "true" || radio.hasAttribute("disabled");
}
function radioTarget(available, from, key, rtl) {
  const first = available.indexOf(true);
  const last = available.lastIndexOf(true);
  if (first < 0) {
    return null;
  }
  if (key === "Home") {
    return first;
  }
  if (key === "End") {
    return last;
  }
  const forward = key === "ArrowDown" || key === (rtl ? "ArrowLeft" : "ArrowRight");
  const backward = key === "ArrowUp" || key === (rtl ? "ArrowRight" : "ArrowLeft");
  if (!forward && !backward) {
    return null;
  }
  const count = available.length;
  const step = forward ? 1 : -1;
  for (let offset = 1; offset <= count; offset++) {
    const index = ((from + step * offset) % count + count) % count;
    if (available[index] === true) {
      return index;
    }
  }
  return null;
}
function isElement8(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
var RadioGroups = class {
  root;
  listener;
  constructor(root) {
    this.root = root;
    this.listener = (event) => this.keydown(event);
    root.addEventListener("keydown", this.listener, true);
  }
  /** Removes the listener, as the session closes. */
  close() {
    this.root.removeEventListener("keydown", this.listener, true);
  }
  keydown(event) {
    if (event.ctrlKey || event.metaKey || event.altKey || event.shiftKey || !isElement8(event.target)) {
      return;
    }
    const current = event.target.closest(RADIO);
    const group = current?.closest(GROUP);
    if (current === null || current === void 0 || group === null || group === void 0) {
      return;
    }
    const radios = [...group.querySelectorAll(RADIO)].filter((radio2) => radio2.closest(GROUP) === group);
    const view = group.ownerDocument.defaultView;
    const rtl = view?.getComputedStyle(group).direction === "rtl";
    const index = radios.indexOf(current);
    const target = radioTarget(
      radios.map((radio2) => !isUnavailable(radio2)),
      index,
      event.key,
      rtl
    );
    if (target === null) {
      return;
    }
    event.preventDefault();
    const radio = radios[target];
    if (radio === void 0 || radio === current) {
      return;
    }
    radio.focus();
    radio.click();
  }
};

// src/toolbars.ts
var TOOLBAR = '[role="toolbar"]';
var KEEPS_ARROWS = [
  "textarea",
  "select",
  '[contenteditable]:not([contenteditable="false"])',
  '[role="textbox"]',
  '[role="searchbox"]',
  '[role="combobox"]',
  '[role="radio"]',
  '[role="slider"]',
  '[role="spinbutton"]',
  '[role="menu"]',
  '[role="menuitem"]',
  '[role="menuitemcheckbox"]',
  '[role="menuitemradio"]',
  '[role="tab"]',
  'input:not([type="checkbox"]):not([type="button"]):not([type="submit"]):not([type="reset"]):not([type="image"])'
].join(",");
var FOCUSABLE2 = ["button:not([disabled])", "a[href]", "input:not([disabled])", '[tabindex]:not([tabindex="-1"])'].join(
  ","
);
function toolbarTarget(count, from, key, rtl) {
  if (count === 0) {
    return null;
  }
  if (key === "Home") {
    return 0;
  }
  if (key === "End") {
    return count - 1;
  }
  const forward = key === (rtl ? "ArrowLeft" : "ArrowRight");
  const backward = key === (rtl ? "ArrowRight" : "ArrowLeft");
  if (!forward && !backward) {
    return null;
  }
  return ((from + (forward ? 1 : -1)) % count + count) % count;
}
function isElement9(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
var Toolbars = class {
  root;
  listener;
  constructor(root) {
    this.root = root;
    this.listener = (event) => this.keydown(event);
    root.addEventListener("keydown", this.listener, true);
  }
  /** Removes the listener, as the session closes. */
  close() {
    this.root.removeEventListener("keydown", this.listener, true);
  }
  keydown(event) {
    if (event.ctrlKey || event.metaKey || event.altKey || event.shiftKey || event.defaultPrevented) {
      return;
    }
    if (!["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key) || !isElement9(event.target)) {
      return;
    }
    const target = event.target;
    const bar = target.closest(TOOLBAR);
    if (bar === null || target.closest(KEEPS_ARROWS) !== null) {
      return;
    }
    const controls = [...bar.querySelectorAll(FOCUSABLE2)].filter(
      (control2) => control2.closest(TOOLBAR) === bar && control2.closest("[popover]") === null && control2.closest(KEEPS_ARROWS) === null && control2.closest("[hidden]") === null
    );
    const current = target.closest(FOCUSABLE2);
    const index = current === null ? -1 : controls.indexOf(current);
    if (index < 0) {
      return;
    }
    const view = bar.ownerDocument.defaultView;
    const rtl = view?.getComputedStyle(bar).direction === "rtl";
    const next = toolbarTarget(controls.length, index, event.key, rtl);
    if (next === null) {
      return;
    }
    event.preventDefault();
    const control = controls[next];
    if (control !== void 0 && control !== current) {
      control.focus();
    }
  }
};

// src/tooltips.ts
var TARGET = "[data-spar-help]";
var PICKER_BUTTON = ".spar-picker-button";
var PICKER_VALUE = ".spar-picker-value";
var DEFAULT_DELAY = 500;
var DEFAULT_OFFSET = 8;
var WARM_WINDOW = 300;
var LEAVE_GRACE = 150;
var realTimers = {
  now: () => performance.now(),
  set: (callback, milliseconds) => setTimeout(callback, milliseconds),
  clear: (handle) => clearTimeout(handle)
};
function isElement10(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
function targetOf(target) {
  if (!isElement10(target)) {
    return null;
  }
  return target.closest(TARGET) ?? target.closest(PICKER_BUTTON);
}
function tipText(target) {
  const help = target.getAttribute("data-spar-help");
  if (help !== null) {
    return help;
  }
  if (!target.matches(PICKER_BUTTON)) {
    return "";
  }
  const value = target.querySelector(PICKER_VALUE);
  return value !== null && value.scrollWidth > value.clientWidth ? value.textContent ?? "" : "";
}
function parseToken(text, unit) {
  const match = /^\s*(-?\d*\.?\d+)\s*(ms|s|px)?\s*$/.exec(text);
  if (match === null) {
    return null;
  }
  const value = Number(match[1]);
  if (unit === "ms") {
    return match[2] === "s" ? value * 1e3 : value;
  }
  return match[2] === "px" || match[2] === void 0 ? value : null;
}
var Tooltips = class {
  root;
  document;
  timers;
  listeners = [];
  /** The shared element, made on first use. */
  tip = null;
  /** The element the tooltip shows for, or is waiting to show for. */
  target = null;
  visible = false;
  showTimer = null;
  hideTimer = null;
  /** When the last tooltip hid, for the warm window. */
  hiddenAt = Number.NEGATIVE_INFINITY;
  observer = null;
  constructor(root, timers = realTimers) {
    this.root = root;
    this.document = root.ownerDocument;
    this.timers = timers;
    this.listen(root, "pointerover", (event) => this.pointerover(event), true);
    this.listen(root, "pointerout", (event) => this.pointerout(event), true);
    this.listen(root, "focusin", (event) => this.focusin(event), true);
    this.listen(root, "focusout", (event) => this.focusout(event), true);
    this.listen(root, "pointerdown", () => this.hide(), true);
    this.listen(this.document, "keydown", (event) => this.keydown(event), true);
    this.listen(this.document, "scroll", () => this.hide(), true);
  }
  /** Removes every listener and the tooltip element, as the session closes. */
  close() {
    this.hide();
    for (const [target, type, listener, capture] of this.listeners) {
      target.removeEventListener(type, listener, capture);
    }
    this.listeners.length = 0;
    this.tip?.remove();
    this.tip = null;
  }
  listen(target, type, listener, capture) {
    target.addEventListener(type, listener, capture);
    this.listeners.push([target, type, listener, capture]);
  }
  inRoot(target) {
    return target !== null && this.root.contains(target);
  }
  // MARK: Events
  pointerover(event) {
    if (event.pointerType === "touch") {
      return;
    }
    const target = targetOf(event.target);
    if (!this.inRoot(target)) {
      return;
    }
    this.cancelHide();
    if (target === this.target) {
      return;
    }
    this.request(target);
  }
  pointerout(event) {
    if (event.pointerType === "touch" || this.target === null) {
      return;
    }
    const to = event.relatedTarget;
    const stays = isElement10(to) && (this.target.contains(to) || (this.tip?.contains(to) ?? false));
    if (!stays && targetOf(event.target) === this.target) {
      this.leave();
    }
  }
  focusin(event) {
    const target = targetOf(event.target);
    if (!this.inRoot(target) || !this.isKeyboardFocus(event.target)) {
      return;
    }
    this.cancelHide();
    if (target !== this.target) {
      this.request(target);
    }
  }
  focusout(event) {
    if (this.target !== null && targetOf(event.target) === this.target) {
      this.hide();
    }
  }
  keydown(event) {
    if (event.key !== "Escape" || !this.visible) {
      return;
    }
    event.preventDefault();
    event.stopPropagation();
    this.hide();
  }
  /** Whether focus on `element` came from the keyboard, which is the only focus that shows a tip. */
  isKeyboardFocus(element) {
    try {
      return element.matches(":focus-visible");
    } catch {
      return true;
    }
  }
  // MARK: Showing and hiding
  /** Shows the tooltip for `target` after the delay, or at once right after another hid. */
  request(target) {
    const wasVisible = this.visible;
    this.hide();
    this.target = target;
    const warm = wasVisible || this.timers.now() - this.hiddenAt < WARM_WINDOW;
    if (warm) {
      this.show();
    } else {
      this.showTimer = this.timers.set(() => this.show(), this.delay());
    }
  }
  /** The pointer left the element and the tooltip: hide after a moment, unless it comes back. */
  leave() {
    if (!this.visible) {
      this.hide();
      return;
    }
    this.cancelHide();
    this.hideTimer = this.timers.set(() => this.hide(), LEAVE_GRACE);
  }
  cancelHide() {
    if (this.hideTimer !== null) {
      this.timers.clear(this.hideTimer);
      this.hideTimer = null;
    }
  }
  show() {
    this.showTimer = null;
    const target = this.target;
    const text = target === null ? "" : tipText(target);
    if (target === null || text === "" || !this.root.contains(target)) {
      this.hide();
      return;
    }
    const tip = this.element();
    const home = target.closest("dialog") ?? this.document.body ?? this.root;
    if (tip.parentNode !== home) {
      home.append(tip);
    }
    tip.textContent = text;
    tip.showPopover?.();
    this.visible = true;
    this.place(tip, target);
    this.watch(target);
  }
  hide() {
    if (this.showTimer !== null) {
      this.timers.clear(this.showTimer);
      this.showTimer = null;
    }
    this.cancelHide();
    this.observer?.disconnect();
    this.observer = null;
    if (this.visible) {
      this.tip?.hidePopover?.();
      this.visible = false;
      this.hiddenAt = this.timers.now();
    }
    this.target = null;
  }
  /** Keeps the text right while it shows, and hides it when its element goes. */
  watch(target) {
    if (typeof MutationObserver === "undefined") {
      return;
    }
    this.observer = new MutationObserver(() => {
      const text = tipText(target);
      if (!this.root.contains(target) || text === "") {
        this.hide();
      } else if (this.tip !== null && this.tip.textContent !== text) {
        this.tip.textContent = text;
        this.place(this.tip, target);
      }
    });
    this.observer.observe(this.root, {
      attributes: true,
      attributeFilter: ["data-spar-help"],
      childList: true,
      characterData: true,
      subtree: true
    });
  }
  element() {
    if (this.tip !== null) {
      return this.tip;
    }
    const tip = this.document.createElement("div");
    tip.className = "spar-tooltip";
    tip.setAttribute("popover", "manual");
    tip.setAttribute("role", "tooltip");
    tip.setAttribute("aria-hidden", "true");
    tip.addEventListener("pointerover", () => this.cancelHide());
    tip.addEventListener("pointerout", (event) => {
      const to = event.relatedTarget;
      const stays = isElement10(to) && ((this.target?.contains(to) ?? false) || tip.contains(to));
      if (!stays) {
        this.leave();
      }
    });
    this.tip = tip;
    return tip;
  }
  place(tip, target) {
    const view = this.document.defaultView;
    const offset = this.token("--spar-popover-offset", "px") ?? DEFAULT_OFFSET;
    const rect = this.anchorRect(target);
    tip.style.left = "0px";
    tip.style.top = "0px";
    placeFixed(
      tip,
      { left: rect.left, top: rect.top - offset, right: rect.right, bottom: rect.bottom + offset },
      { width: view?.innerWidth ?? 0, height: view?.innerHeight ?? 0 }
    );
  }
  /**
   * The rectangle the tooltip sits beside. An element with `display: contents` (a menu's anchor)
   * has no box of its own, and reports a rectangle of zeros, which would put the tooltip at the
   * window's corner; its rectangle is that of the boxes of its content instead.
   */
  anchorRect(target) {
    const own = target.getBoundingClientRect();
    const view = this.document.defaultView;
    if (typeof view?.getComputedStyle !== "function" || view.getComputedStyle(target).display !== "contents") {
      return own;
    }
    const union = { left: Infinity, top: Infinity, right: -Infinity, bottom: -Infinity };
    const add = (element) => {
      if (element.hasAttribute("popover")) {
        return;
      }
      if (view.getComputedStyle(element).display === "contents") {
        for (const child of element.children) {
          add(child);
        }
        return;
      }
      const rect = element.getBoundingClientRect();
      if (rect.width > 0 || rect.height > 0) {
        union.left = Math.min(union.left, rect.left);
        union.top = Math.min(union.top, rect.top);
        union.right = Math.max(union.right, rect.right);
        union.bottom = Math.max(union.bottom, rect.bottom);
      }
    };
    for (const child of target.children) {
      add(child);
    }
    return union.left <= union.right ? union : own;
  }
  delay() {
    return this.token("--spar-tooltip-delay", "ms") ?? DEFAULT_DELAY;
  }
  token(name, unit) {
    const view = this.document.defaultView;
    if (typeof view?.getComputedStyle !== "function") {
      return null;
    }
    return parseToken(view.getComputedStyle(this.root).getPropertyValue(name), unit);
  }
};

// src/scroll.ts
var SCROLL_ALIGNMENTS = /* @__PURE__ */ new Set(["start", "center", "end", "nearest"]);
function pixels(value) {
  const parsed = Number.parseFloat(value ?? "");
  return Number.isFinite(parsed) ? parsed : 0;
}
var SCROLLING = /* @__PURE__ */ new Set(["auto", "scroll"]);
function nearestScroller(element) {
  const view = element.ownerDocument?.defaultView;
  if (!view || typeof view.getComputedStyle !== "function") {
    return null;
  }
  for (let at = element.parentNode; at !== null; at = at.parentNode) {
    if (typeof at.getBoundingClientRect !== "function") {
      continue;
    }
    if (at === element.ownerDocument?.documentElement || at === element.ownerDocument?.body) {
      break;
    }
    const style = view.getComputedStyle(at);
    const vertical = SCROLLING.has(style.overflowY) && at.scrollHeight > at.clientHeight;
    const horizontal = SCROLLING.has(style.overflowX) && at.scrollWidth > at.clientWidth;
    if (vertical || horizontal) {
      return at;
    }
  }
  return null;
}
function scrollDelta(start2, end, viewStart, viewEnd, alignment) {
  switch (alignment) {
    case "start":
      return start2 - viewStart;
    case "end":
      return end - viewEnd;
    case "center":
      return (start2 + end) / 2 - (viewStart + viewEnd) / 2;
    case "nearest": {
      if (start2 >= viewStart && end <= viewEnd) {
        return 0;
      }
      if (end - start2 > viewEnd - viewStart) {
        return start2 >= viewStart && start2 < viewEnd ? 0 : start2 - viewStart;
      }
      return start2 < viewStart ? start2 - viewStart : end - viewEnd;
    }
  }
}
function scrollWithinNearest(element, alignment) {
  const scroller = nearestScroller(element);
  if (scroller === null) {
    return null;
  }
  const box = element.getBoundingClientRect();
  const port = scrollPort(scroller, element.ownerDocument?.defaultView);
  if (scrollsAlongInline(scroller)) {
    scroller.scrollLeft += scrollDelta(box.left, box.right, port.left, port.right, alignment);
    return scroller;
  }
  scroller.scrollTop += scrollDelta(box.top, box.bottom, port.top, port.bottom, alignment);
  scroller.scrollLeft += scrollDelta(box.left, box.right, port.left, port.right, "nearest");
  return scroller;
}
function scrollsAlongInline(scroller) {
  if (typeof scroller.getAttribute !== "function" || scroller.getAttribute("data-spar-scroll-position") === null) {
    return false;
  }
  const classes = (scroller.getAttribute("class") ?? "").split(/\s+/);
  return classes.includes("spar-scroll-x") && !classes.includes("spar-scroll-y");
}
function scrollPort(scroller, view) {
  const style = view?.getComputedStyle(scroller);
  const frame = scroller.getBoundingClientRect();
  return {
    top: frame.top + scroller.clientTop + pixels(style?.scrollPaddingTop),
    bottom: frame.top + scroller.clientTop + scroller.clientHeight - pixels(style?.scrollPaddingBottom),
    left: frame.left + scroller.clientLeft + pixels(style?.scrollPaddingLeft),
    right: frame.left + scroller.clientLeft + scroller.clientWidth - pixels(style?.scrollPaddingRight)
  };
}

// src/drag.ts
var SOURCE = "[data-spar-drag]";
var DESTINATION = "[data-spar-drop]";
var DRAGGING = "spar-dragging";
var TARGETED = "spar-drop-targeted";
var REFUSED = "spar-drop-refused";
var PREVIEW = "spar-drag-preview";
var ACTIVE = "spar-drag-active";
var REFUSING = "spar-drag-refusing";
var DEFAULT_THRESHOLD = 4;
var DEFAULT_HOLD = 400;
var TOUCH_SLOP = 8;
var EDGE = 32;
var EDGE_SPEED = 16;
var INHERITED_TEXT = [
  "font-family",
  "font-size",
  "font-weight",
  "font-style",
  "font-variant-numeric",
  "line-height",
  "letter-spacing",
  "color",
  "text-align",
  "direction"
];
var KEEP_FOCUS_WINDOW = 1e4;
var CLICK_WINDOW = 500;
var CONTROLS = /* @__PURE__ */ new Set(["button", "input", "select", "textarea", "a"]);
var CONTROL_ROLES = /* @__PURE__ */ new Set([
  "button",
  "checkbox",
  "radio",
  "switch",
  "link",
  "menuitem",
  "option",
  "tab",
  "textbox",
  "slider",
  "spinbutton",
  "combobox",
  "searchbox"
]);
function pageEnvironment(document2) {
  const view = document2.defaultView;
  return {
    now: () => performance.now(),
    set: (callback, milliseconds) => setTimeout(callback, milliseconds),
    clear: (handle) => clearTimeout(handle),
    frame: (callback) => view?.requestAnimationFrame(callback) ?? setTimeout(callback, 16),
    cancelFrame: (handle) => view?.cancelAnimationFrame(handle),
    elementsAt: (x, y) => typeof document2.elementsFromPoint === "function" ? document2.elementsFromPoint(x, y) : []
  };
}
function parseDragToken(text, unit) {
  const match = /^\s*(\d*\.?\d+)\s*(ms|s|px)?\s*$/.exec(text);
  if (match === null) {
    return null;
  }
  const value = Number(match[1]);
  if (unit === "ms") {
    return match[2] === "s" ? value * 1e3 : match[2] === "px" ? null : value;
  }
  return match[2] === "px" || match[2] === void 0 ? value : null;
}
function destinationAt(elements, token, root) {
  for (const element of elements) {
    for (let at = element.closest(DESTINATION); at !== null; at = at.parentElement?.closest(DESTINATION) ?? null) {
      if (!root.contains(at)) {
        break;
      }
      if (at.getAttribute("data-spar-drop") === token) {
        return at;
      }
    }
  }
  return null;
}
function edgeStep(position, start2, end) {
  const size = Math.min(EDGE, (end - start2) / 4);
  if (size <= 0) {
    return 0;
  }
  if (position < start2 + size) {
    return -Math.ceil(EDGE_SPEED * Math.min(1, (start2 + size - position) / size));
  }
  if (position > end - size) {
    return Math.ceil(EDGE_SPEED * Math.min(1, (position - (end - size)) / size));
  }
  return 0;
}
function destinationName(element) {
  const label = element.getAttribute("aria-label")?.trim();
  if (label) {
    return label;
  }
  return (element.textContent ?? "").replace(/\s+/g, " ").trim();
}
function refusalText(element, reason) {
  const name = destinationName(element);
  return `${name ? `${name}, ` : ""}refused: ${reason}`;
}
function isControl(element) {
  if (CONTROLS.has(element.localName)) {
    return true;
  }
  const role = element.getAttribute("role");
  return role !== null && CONTROL_ROLES.has(role);
}
function isElement11(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
var Drags = class _Drags {
  root;
  document;
  environment;
  listeners = [];
  press = null;
  drag = null;
  /** Until when the click after a drag is swallowed. */
  swallowClickUntil = Number.NEGATIVE_INFINITY;
  scrollFrame = null;
  /** Puts the page's classes back if a frame from Swift replaces a class list mid-drag. */
  classWatch = null;
  /** Makes new draggable elements reachable from the keyboard. */
  sources = null;
  /** The attributes this module added to each draggable element, to take off again. */
  prepared = /* @__PURE__ */ new Map();
  hint = null;
  /** After the keyboard's drag ends: where the focus goes once Swift's answer has changed the page. */
  keeper = null;
  live = null;
  hintId;
  static sessions = 0;
  constructor(root, environment) {
    this.root = root;
    this.document = root.ownerDocument;
    this.environment = environment ?? pageEnvironment(this.document);
    _Drags.sessions += 1;
    this.hintId = `spar-drag-hint-${_Drags.sessions}`;
    const view = this.document.defaultView;
    this.listen(root, "pointerdown", (event) => this.pointerdown(event), { capture: true });
    this.listen(this.document, "pointermove", (event) => this.pointermove(event), { capture: true });
    this.listen(this.document, "pointerup", (event) => this.pointerup(event), { capture: true });
    this.listen(this.document, "pointercancel", (event) => this.pointercancel(event), { capture: true });
    this.listen(root, "touchmove", (event) => this.touchmove(event), { capture: true, passive: false });
    this.listen(root, "dragstart", (event) => this.nativeDragstart(event), { capture: true });
    this.listen(root, "click", (event) => this.click(event), { capture: true });
    this.listen(root, "contextmenu", (event) => this.contextmenu(event), { capture: true });
    this.listen(this.document, "keydown", (event) => this.keydown(event), { capture: true });
    this.listen(root, "focusout", (event) => this.focusout(event), { capture: true });
    if (view !== null) {
      this.listen(view, "blur", () => this.cancel(), {});
    }
    if (typeof MutationObserver !== "undefined") {
      this.sources = new MutationObserver((records) => this.sourcesChanged(records));
      this.sources.observe(root, { subtree: true, childList: true, attributes: true, attributeFilter: ["data-spar-drag"] });
    }
    for (const source of root.querySelectorAll?.(SOURCE) ?? []) {
      this.prepare(source);
    }
  }
  /**
   * Called when a drag has ended, after its events, with a test of whether the pointer is now
   * over an element: by a hit test at the last pointer position, or, after a keyboard drag, by
   * the page's own hover state.
   */
  onEnd = null;
  /** Whether a drag is in progress, from the pointer or the keyboard. */
  get isDragging() {
    return this.drag !== null;
  }
  /** Ends any drag, and removes every listener and element this module added. */
  close() {
    this.cancel();
    this.clearPress();
    for (const [target, type, listener, options] of this.listeners) {
      target.removeEventListener(type, listener, options);
    }
    this.listeners.length = 0;
    this.sources?.disconnect();
    for (const element of [...this.prepared.keys()]) {
      this.unprepare(element);
    }
    this.stopKeepingFocus();
    this.hint?.remove();
    this.hint = null;
    this.live?.remove();
    this.live = null;
  }
  listen(target, type, listener, options) {
    target.addEventListener(type, listener, options);
    this.listeners.push([target, type, listener, options]);
  }
  // MARK: Pointer
  pointerdown(event) {
    this.swallowClickUntil = Number.NEGATIVE_INFINITY;
    if (this.drag !== null || event.button !== 0 || event.isPrimary === false) {
      return;
    }
    const source = isElement11(event.target) ? event.target.closest(SOURCE) : null;
    if (source === null || !this.root.contains(source) || this.isUnavailable(source)) {
      return;
    }
    this.clearPress();
    this.press = {
      source,
      pointerId: event.pointerId,
      pointerType: event.pointerType,
      x: event.clientX,
      y: event.clientY,
      hold: null
    };
    if (event.pointerType === "touch") {
      const press = this.press;
      press.hold = this.environment.set(() => {
        press.hold = null;
        if (this.press === press) {
          this.begin(press, press.x, press.y);
        }
      }, this.token("--spar-drag-hold", "ms") ?? DEFAULT_HOLD);
    }
  }
  pointermove(event) {
    const press = this.press;
    if (press !== null && event.pointerId === press.pointerId) {
      const distance = Math.hypot(event.clientX - press.x, event.clientY - press.y);
      if (press.pointerType === "touch") {
        if (distance > TOUCH_SLOP) {
          this.clearPress();
        }
        return;
      }
      if (distance >= (this.token("--spar-drag-threshold", "px") ?? DEFAULT_THRESHOLD)) {
        this.begin(press, event.clientX, event.clientY);
      }
      return;
    }
    const pointer = this.drag?.pointer;
    if (pointer === void 0 || pointer === null || event.pointerId !== pointer.id) {
      return;
    }
    event.preventDefault();
    pointer.x = event.clientX;
    pointer.y = event.clientY;
    this.follow();
    this.startScrolling();
  }
  pointerup(event) {
    if (this.press !== null && event.pointerId === this.press.pointerId) {
      this.clearPress();
      return;
    }
    const drag = this.drag;
    if (drag?.pointer === null || drag?.pointer === void 0 || event.pointerId !== drag.pointer.id) {
      return;
    }
    drag.pointer.x = event.clientX;
    drag.pointer.y = event.clientY;
    this.retarget();
    const target = drag.target;
    if (target === null) {
      this.end("cancelled");
      return;
    }
    if (drag.refused.has(target)) {
      this.end("refused");
      return;
    }
    const box = target.getBoundingClientRect();
    this.end("dropped", { x: event.clientX - box.left, y: event.clientY - box.top });
  }
  pointercancel(event) {
    if (this.press !== null && event.pointerId === this.press.pointerId) {
      this.clearPress();
    } else if (this.drag?.pointer?.id === event.pointerId) {
      this.cancel();
    }
  }
  touchmove(event) {
    if (this.drag?.pointer !== null && this.drag?.pointer !== void 0 && event.cancelable) {
      event.preventDefault();
    }
  }
  nativeDragstart(event) {
    if (isElement11(event.target) && event.target.closest(SOURCE) !== null) {
      event.preventDefault();
    }
  }
  click(event) {
    if (this.environment.now() <= this.swallowClickUntil) {
      this.swallowClickUntil = Number.NEGATIVE_INFINITY;
      event.preventDefault();
      event.stopImmediatePropagation();
    }
  }
  contextmenu(event) {
    if (this.drag?.pointer !== null && this.drag?.pointer !== void 0) {
      event.preventDefault();
      event.stopImmediatePropagation();
    } else if (this.press?.pointerType === "touch") {
      this.clearPress();
    }
  }
  clearPress() {
    if (this.press?.hold !== null && this.press?.hold !== void 0) {
      this.environment.clear(this.press.hold);
    }
    this.press = null;
  }
  /** A press became a drag. */
  begin(press, x, y) {
    this.clearPress();
    const source = press.source;
    const token = source.getAttribute("data-spar-drag");
    if (token === null || !this.root.contains(source)) {
      return;
    }
    try {
      source.setPointerCapture?.(press.pointerId);
    } catch {
    }
    const box = source.getBoundingClientRect();
    const preview = this.preview(source, box);
    this.drag = {
      source,
      token,
      target: null,
      pointer: { id: press.pointerId, x, y, dx: press.x - box.left, dy: press.y - box.top, preview },
      places: [],
      refused: /* @__PURE__ */ new Map()
    };
    this.document.documentElement?.classList.add(ACTIVE);
    this.document.getSelection?.()?.removeAllRanges();
    this.mark(source, DRAGGING);
    source.dispatchEvent(new CustomEvent("spar-dragstart"));
    this.follow();
  }
  /** A copy of the source's box that follows the pointer, in the top layer. */
  preview(source, box) {
    const preview = source.cloneNode(true);
    for (const element of [preview, ...preview.querySelectorAll("*")]) {
      for (const name of ["id", "data-spar-drag", "data-spar-drop", "data-spar-help", "tabindex", "aria-describedby", "aria-roledescription"]) {
        element.removeAttribute(name);
      }
    }
    preview.classList.remove(DRAGGING, TARGETED, REFUSED);
    preview.classList.add(PREVIEW);
    preview.setAttribute("aria-hidden", "true");
    preview.setAttribute("popover", "manual");
    preview.inert = true;
    const computed = this.document.defaultView?.getComputedStyle(source);
    for (const property of INHERITED_TEXT) {
      const value = computed?.getPropertyValue(property);
      if (value) {
        preview.style.setProperty(property, value);
      }
    }
    preview.style.width = `${box.width}px`;
    preview.style.height = `${box.height}px`;
    preview.style.left = `${box.left}px`;
    preview.style.top = `${box.top}px`;
    const home = source.closest("dialog") ?? this.document.body ?? this.root;
    home.append(preview);
    try {
      preview.showPopover?.();
    } catch {
    }
    return preview;
  }
  /** Moves the preview to the pointer and finds the destination under it. */
  follow() {
    const pointer = this.drag?.pointer;
    if (pointer === null || pointer === void 0) {
      return;
    }
    pointer.preview.style.left = `${pointer.x - pointer.dx}px`;
    pointer.preview.style.top = `${pointer.y - pointer.dy}px`;
    this.retarget();
  }
  retarget() {
    const drag = this.drag;
    if (drag?.pointer === null || drag?.pointer === void 0) {
      return;
    }
    const elements = this.environment.elementsAt(drag.pointer.x, drag.pointer.y).filter((element) => !drag.pointer?.preview.contains(element));
    this.target(destinationAt(elements, drag.token, this.root));
  }
  /** Highlights `target`, if it isn't already, and tells Swift about the change. */
  target(target) {
    const drag = this.drag;
    if (drag === null || drag.target === target) {
      return;
    }
    const previous = drag.target;
    drag.target = target;
    if (previous !== null) {
      this.unmark(previous, TARGETED);
      previous.dispatchEvent(new CustomEvent("spar-dragleave"));
    }
    if (target !== null) {
      this.mark(target, TARGETED);
      target.dispatchEvent(new CustomEvent("spar-dragenter"));
    }
    this.showRefusing();
  }
  /**
   * Swift's verdicts on the drag in progress: each destination with the reason it refuses the
   * drag, or `null` when it takes it again. Ignored when no drag runs, and for an element that
   * is not a destination of the drag's token.
   */
  refuse(verdicts) {
    const drag = this.drag;
    if (drag === null) {
      return;
    }
    for (const { element, reason } of verdicts) {
      if (reason === null) {
        this.unrefuse(drag, element);
        continue;
      }
      if (element.getAttribute("data-spar-drop") !== drag.token) {
        continue;
      }
      const description = drag.refused.get(element)?.description ?? element.getAttribute("aria-description");
      drag.refused.set(element, { reason, description });
      element.setAttribute("aria-description", reason);
      this.mark(element, REFUSED);
      if (element === drag.target && drag.pointer === null) {
        this.announce(refusalText(element, reason));
      }
    }
    this.showRefusing();
  }
  /** Takes a destination's refusal off, putting back the description it had. */
  unrefuse(drag, element) {
    const refused = drag.refused.get(element);
    if (refused === void 0) {
      return;
    }
    drag.refused.delete(element);
    this.unmark(element, REFUSED);
    if (refused.description === null) {
      element.removeAttribute("aria-description");
    } else {
      element.setAttribute("aria-description", refused.description);
    }
  }
  /** Shows the cursor that says no while a pointer drag is over a refusing destination. */
  showRefusing() {
    const drag = this.drag;
    const refusing = drag !== null && drag.pointer !== null && drag.target !== null && drag.refused.has(drag.target);
    this.document.documentElement?.classList.toggle(REFUSING, refusing);
  }
  /** Scrolls a scroller under the pointer while the pointer is near its edge. */
  startScrolling() {
    if (this.scrollFrame !== null) {
      return;
    }
    const step = () => {
      this.scrollFrame = null;
      const pointer = this.drag?.pointer;
      if (pointer === null || pointer === void 0 || !this.scrollAtEdge(pointer.x, pointer.y)) {
        return;
      }
      this.retarget();
      this.scrollFrame = this.environment.frame(step);
    };
    this.scrollFrame = this.environment.frame(step);
  }
  /** Scrolls the nearest scroller under the point whose edge it is near; returns whether one moved. */
  scrollAtEdge(x, y) {
    const view = this.document.defaultView;
    const under = this.environment.elementsAt(x, y).find((element) => !this.drag?.pointer?.preview.contains(element));
    for (let at = under ?? null; at !== null && at !== this.document.body; at = at.parentElement) {
      if (at === this.document.documentElement || view === null) {
        break;
      }
      const style = view.getComputedStyle(at);
      const box = at.getBoundingClientRect();
      const scroller = at;
      const scrollsY = /auto|scroll/.test(style.overflowY) && scroller.scrollHeight > scroller.clientHeight;
      const scrollsX = /auto|scroll/.test(style.overflowX) && scroller.scrollWidth > scroller.clientWidth;
      const dy = scrollsY ? edgeStep(y, box.top, box.bottom) : 0;
      const dx = scrollsX ? edgeStep(x, box.left, box.right) : 0;
      if (dx === 0 && dy === 0) {
        continue;
      }
      const before = [scroller.scrollLeft, scroller.scrollTop];
      scroller.scrollLeft += dx;
      scroller.scrollTop += dy;
      if (scroller.scrollLeft !== before[0] || scroller.scrollTop !== before[1]) {
        return true;
      }
    }
    return false;
  }
  // MARK: Ending
  /** Ends a drag without a drop. */
  cancel() {
    if (this.drag !== null) {
      this.end("cancelled");
    }
  }
  /**
   * Ends the drag: a drop on the destination, with where it landed, or none; then
   * `spar-dragend` on the source. A destination still highlighted after a cancel or a refusal
   * is left first. Every refusal comes off.
   */
  end(how, at) {
    const drag = this.drag;
    if (drag === null) {
      return;
    }
    this.drag = null;
    if (this.scrollFrame !== null) {
      this.environment.cancelFrame(this.scrollFrame);
      this.scrollFrame = null;
    }
    this.classWatch?.disconnect();
    this.classWatch = null;
    if (drag.pointer !== null) {
      drag.pointer.preview.remove();
      this.document.documentElement?.classList.remove(ACTIVE);
      try {
        drag.source.releasePointerCapture?.(drag.pointer.id);
      } catch {
      }
      this.swallowClickUntil = this.environment.now() + CLICK_WINDOW;
    }
    drag.source.classList.remove(DRAGGING);
    for (const element of [...drag.refused.keys()]) {
      this.unrefuse(drag, element);
    }
    this.document.documentElement?.classList.remove(REFUSING);
    const target = drag.target;
    if (target !== null) {
      target.classList.remove(TARGETED);
      if (how === "dropped" && at !== void 0) {
        target.dispatchEvent(new CustomEvent("spar-drop", { detail: { x: at.x, y: at.y } }));
      } else {
        target.dispatchEvent(new CustomEvent("spar-dragleave"));
      }
    }
    const outcome = how === "refused" ? target !== null ? "refused" : "cancelled" : target !== null && at !== void 0 ? how : "cancelled";
    drag.source.dispatchEvent(new CustomEvent("spar-dragend", { detail: outcome }));
    if (this.onEnd !== null) {
      const last = drag.pointer === null ? null : { x: drag.pointer.x, y: drag.pointer.y };
      this.onEnd(
        (element) => last === null ? element.matches(":hover") : this.environment.elementsAt(last.x, last.y).includes(element)
      );
    }
  }
  // MARK: Keyboard
  keydown(event) {
    if (event.isComposing) {
      return;
    }
    const drag = this.drag;
    if (drag?.pointer !== null && drag?.pointer !== void 0) {
      if (event.key === "Escape") {
        event.preventDefault();
        event.stopPropagation();
        this.cancel();
      }
      return;
    }
    if (drag !== null) {
      this.keyboardStep(drag, event);
      return;
    }
    const source = event.target;
    if (event.key !== " " && event.key !== "Enter" || typeof source?.matches !== "function" || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey || !isElement11(source) || !source.matches(SOURCE) || !this.root.contains(source) || isControl(source) || this.isUnavailable(source)) {
      return;
    }
    event.preventDefault();
    event.stopPropagation();
    this.pickUp(source);
  }
  pickUp(source) {
    const token = source.getAttribute("data-spar-drag");
    if (token === null) {
      return;
    }
    const places = [...this.root.querySelectorAll(DESTINATION)].filter(
      (element) => element.getAttribute("data-spar-drop") === token && this.isReachable(element)
    );
    this.drag = { source, token, target: null, pointer: null, places, refused: /* @__PURE__ */ new Map() };
    this.mark(source, DRAGGING);
    source.dispatchEvent(new CustomEvent("spar-dragstart"));
    const count = places.length === 1 ? "1 place" : `${places.length} places`;
    this.announce(
      places.length === 0 ? "Picked up. There is no place to drop it. Escape cancels." : `Picked up, ${count} to drop. Arrow keys choose a place, Enter drops, Escape cancels.`
    );
  }
  keyboardStep(drag, event) {
    const forward = ["ArrowDown", "ArrowRight"];
    const backward = ["ArrowUp", "ArrowLeft"];
    let step = 0;
    if (forward.includes(event.key) || event.key === "Tab" && !event.shiftKey) {
      step = 1;
    } else if (backward.includes(event.key) || event.key === "Tab" && event.shiftKey) {
      step = -1;
    }
    if (step !== 0) {
      event.preventDefault();
      event.stopPropagation();
      if (drag.places.length === 0) {
        return;
      }
      const index = drag.target === null ? -1 : drag.places.indexOf(drag.target);
      const next = index < 0 ? step > 0 ? 0 : drag.places.length - 1 : (index + step + drag.places.length) % drag.places.length;
      const place = drag.places[next] ?? null;
      this.target(place);
      if (place !== null) {
        scrollWithinNearest(place, "nearest");
        const name = destinationName(place);
        const refused = drag.refused.get(place);
        const where = `drop place ${next + 1} of ${drag.places.length}`;
        this.announce(
          refused !== void 0 ? `${refusalText(place, refused.reason)}, ${where}` : `${name ? `${name}, ` : ""}${where}`
        );
      }
      return;
    }
    if (event.key === " ") {
      event.preventDefault();
      event.stopPropagation();
      return;
    }
    if (event.key === "Enter") {
      event.preventDefault();
      event.stopPropagation();
      const target = drag.target;
      if (target === null) {
        return;
      }
      const refused = drag.refused.get(target);
      if (refused !== void 0) {
        const message = `Not dropped. ${refusalText(target, refused.reason)}.`;
        this.end("refused");
        this.keepFocus(drag.source, null);
        this.announce(message);
        return;
      }
      const box = target.getBoundingClientRect();
      const name = destinationName(target);
      this.end("dropped", { x: box.width / 2, y: box.height / 2 });
      this.keepFocus(drag.source, target);
      this.announce(name ? `Dropped on ${name}.` : "Dropped.");
      return;
    }
    if (event.key === "Escape") {
      event.preventDefault();
      event.stopPropagation();
      this.cancel();
      this.keepFocus(drag.source, null);
      this.announce("Cancelled.");
    }
  }
  /**
   * Keeps the keyboard's focus once the drag has ended, whatever Swift's answer does to the
   * page: when the frame that answers takes the focus away, the focus goes to the dragged
   * element if it is still in the page, or else to a draggable element of the same type and
   * text that the frame added, the item in its new place, preferring one in the destination,
   * or else to the destination itself. Watching ends when the focus lands, when something else
   * takes it, or after a while with no answer.
   */
  keepFocus(source, target) {
    this.stopKeepingFocus();
    if (typeof MutationObserver === "undefined") {
      return;
    }
    const observer = new MutationObserver((records) => this.restoreFocus(records));
    observer.observe(this.root, { childList: true, subtree: true });
    this.keeper = {
      source,
      token: source.getAttribute("data-spar-drag") ?? "",
      text: (source.textContent ?? "").trim(),
      target,
      observer,
      timer: this.environment.set(() => this.stopKeepingFocus(), KEEP_FOCUS_WINDOW)
    };
  }
  stopKeepingFocus() {
    if (this.keeper === null) {
      return;
    }
    this.keeper.observer.disconnect();
    this.environment.clear(this.keeper.timer);
    this.keeper = null;
  }
  restoreFocus(records) {
    const keeper = this.keeper;
    if (keeper === null) {
      return;
    }
    const active = this.document.activeElement;
    if (active !== null && active !== this.document.body && active !== this.document.documentElement) {
      if (active !== keeper.source) {
        this.stopKeepingFocus();
      }
      return;
    }
    if (keeper.source.isConnected) {
      keeper.source.focus();
      this.stopKeepingFocus();
      return;
    }
    const added = [];
    for (const record2 of records) {
      for (const node of record2.addedNodes) {
        if (!isElement11(node)) {
          continue;
        }
        if (node.matches(SOURCE)) {
          added.push(node);
        }
        added.push(...node.querySelectorAll(SOURCE));
      }
    }
    const same = added.filter(
      (element) => element.isConnected && element.getAttribute("data-spar-drag") === keeper.token && (element.textContent ?? "").trim() === keeper.text
    );
    const moved = same.find((element) => keeper.target?.contains(element) ?? false) ?? same[0];
    if (moved !== void 0) {
      moved.focus();
    } else if (keeper.target?.isConnected === true) {
      this.focusDestination(keeper.target);
    }
    this.stopKeepingFocus();
  }
  /** Focuses a destination, giving it a `tabindex` of -1 for as long as it has the focus. */
  focusDestination(target) {
    if (!target.hasAttribute("tabindex")) {
      target.setAttribute("tabindex", "-1");
      target.addEventListener("blur", () => target.removeAttribute("tabindex"), { once: true });
    }
    target.focus();
  }
  /** The keyboard's drag ends when its source loses the focus, as to a click elsewhere. */
  focusout(event) {
    const drag = this.drag;
    if (drag !== null && drag.pointer === null && event.target === drag.source) {
      this.cancel();
      this.announce("Cancelled.");
    }
  }
  announce(text) {
    if (this.live === null) {
      const live = this.document.createElement("div");
      live.className = "spar-visually-hidden";
      live.setAttribute("role", "status");
      live.setAttribute("aria-live", "polite");
      (this.document.body ?? this.root).append(live);
      this.live = live;
    }
    this.live.textContent = "";
    this.live.textContent = text;
  }
  // MARK: Draggable elements
  sourcesChanged(records) {
    for (const record2 of records) {
      if (record2.type === "attributes" && isElement11(record2.target)) {
        if (record2.target.hasAttribute("data-spar-drag")) {
          this.prepare(record2.target);
        } else {
          this.unprepare(record2.target);
        }
        continue;
      }
      for (const node of record2.addedNodes) {
        if (!isElement11(node)) {
          continue;
        }
        if (node.matches(SOURCE)) {
          this.prepare(node);
        }
        for (const source of node.querySelectorAll(SOURCE)) {
          this.prepare(source);
        }
      }
      for (const node of record2.removedNodes) {
        if (isElement11(node) && !this.root.contains(node)) {
          for (const element of this.prepared.keys()) {
            if (element === node || node.contains(element)) {
              this.prepared.delete(element);
            }
          }
        }
      }
    }
  }
  /**
   * Makes a draggable element reachable from the keyboard: focusable when it isn't already a
   * control, described as draggable, and pointing at the shared hint.
   */
  prepare(element) {
    if (this.prepared.has(element)) {
      return;
    }
    const added = [];
    const set = (name, value) => {
      if (!element.hasAttribute(name)) {
        element.setAttribute(name, value);
        added.push(name);
      }
    };
    if (!isControl(element)) {
      set("tabindex", "0");
    }
    set("aria-roledescription", "draggable");
    set("aria-describedby", this.hintElement().id);
    this.prepared.set(element, added);
  }
  unprepare(element) {
    for (const name of this.prepared.get(element) ?? []) {
      element.removeAttribute(name);
    }
    this.prepared.delete(element);
  }
  hintElement() {
    if (this.hint === null) {
      const hint = this.document.createElement("div");
      hint.id = this.hintId;
      hint.hidden = true;
      hint.textContent = "Press Space or Enter to pick it up, then the arrow keys to choose a place.";
      (this.document.body ?? this.root).append(hint);
      this.hint = hint;
    }
    return this.hint;
  }
  // MARK: Helpers
  isUnavailable(element) {
    return element.getAttribute("aria-disabled") === "true" || element.hasAttribute("disabled") || element.closest("[inert]") !== null;
  }
  /** Whether a destination is on screen to choose: rendered, and not behind a modal dialog. */
  isReachable(element) {
    return element.getClientRects().length > 0 && element.closest("[inert]") === null;
  }
  /**
   * Adds one of the page's classes, and keeps it: a frame from Swift sets the whole class
   * list, and would otherwise take it off mid-drag.
   */
  mark(element, name) {
    element.classList.add(name);
    if (typeof MutationObserver === "undefined") {
      return;
    }
    this.classWatch ??= new MutationObserver(() => this.restoreClasses());
    this.classWatch.observe(element, { attributes: true, attributeFilter: ["class", "aria-description"] });
  }
  unmark(element, name) {
    element.classList.remove(name);
  }
  restoreClasses() {
    const drag = this.drag;
    if (drag === null) {
      return;
    }
    if (!drag.source.classList.contains(DRAGGING)) {
      drag.source.classList.add(DRAGGING);
    }
    if (drag.target !== null && !drag.target.classList.contains(TARGETED)) {
      drag.target.classList.add(TARGETED);
    }
    for (const [element, refused] of drag.refused) {
      if (!element.classList.contains(REFUSED)) {
        element.classList.add(REFUSED);
      }
      const description = element.getAttribute("aria-description");
      if (description !== refused.reason) {
        refused.description = description;
        element.setAttribute("aria-description", refused.reason);
      }
    }
  }
  token(name, unit) {
    const view = this.document.defaultView;
    if (typeof view?.getComputedStyle !== "function") {
      return null;
    }
    return parseDragToken(view.getComputedStyle(this.root).getPropertyValue(name), unit);
  }
};

// src/hover.ts
var HOVER_EVENTS = /* @__PURE__ */ new Set(["pointerenter", "pointerleave"]);
function hoverIsHeard(event, dragging) {
  return !dragging && event.pointerType !== "touch";
}
var HoverReports = class {
  senders = /* @__PURE__ */ new WeakMap();
  /** Whether Swift thinks the pointer is over each element; absent means not. */
  told = /* @__PURE__ */ new WeakMap();
  /** The elements that heard a hover event while a drag ran. */
  held = /* @__PURE__ */ new Set();
  /** Starts reporting `kind` on `element` with `send`, replacing an earlier one. */
  listen(element, kind, send) {
    const senders = this.senders.get(element) ?? {};
    senders[kind] = send;
    this.senders.set(element, senders);
  }
  /** Stops reporting `kind` on `element`. */
  unlisten(element, kind) {
    const senders = this.senders.get(element);
    if (senders !== void 0) {
      delete senders[kind];
    }
  }
  /**
   * An event of `kind` on `element` that is due now. Returns whether Swift should hear it: not
   * when it says what Swift already knows, as the browser's own enter or leave after a drag
   * that `reconcile` has reported.
   */
  report(element, kind) {
    const over = kind === "pointerenter";
    if (over === (this.told.get(element) ?? false)) {
      return false;
    }
    this.told.set(element, over);
    return true;
  }
  /** An event on `element` that a drag kept from Swift. */
  hold(element) {
    this.held.add(element);
  }
  /**
   * The drag ended: tells Swift what the held events changed. An element no longer in the page
   * is left alone, since the runtime has already told the view that is gone.
   */
  reconcile(isOver) {
    const held = [...this.held];
    this.held.clear();
    for (const element of held) {
      if (!element.isConnected) {
        continue;
      }
      const over = isOver(element);
      if (over === (this.told.get(element) ?? false)) {
        continue;
      }
      const send = this.senders.get(element)?.[over ? "pointerenter" : "pointerleave"];
      if (send !== void 0) {
        this.told.set(element, over);
        send();
      }
    }
  }
};

// src/files.ts
var FILE_CALLS = {
  chooseFiles: ["int", "string", "bool"],
  readFile: ["int", "int", "int", "int"],
  releaseFile: ["int"],
  saveFile: ["int", "string", "string"],
  writeFile: ["int", "int", "int", "bytes"],
  finishFile: ["int", "int"],
  cancelFile: ["int"]
};
var MAX_READ = 512 * 1024;
var PageFiles = class {
  root;
  opened = /* @__PURE__ */ new Map();
  nextFile = 1;
  saves = /* @__PURE__ */ new Map();
  options;
  /** How many answers each read still has coming: a read Swift asked for again has two. */
  reads = /* @__PURE__ */ new Map();
  constructor(root, options = {}) {
    this.root = root;
    this.options = options;
    if (options.host !== void 0) {
      options.host.answer = (answer) => this.answer(answer);
    }
  }
  /** Runs a file call whose arguments the renderer has checked. */
  call(method, args) {
    if (method === "readFile") {
      const id = args[0];
      this.reads.set(id, (this.reads.get(id) ?? 0) + 1);
    }
    const host = this.options.host;
    if (host !== void 0) {
      host.call(
        method,
        args.map((arg) => arg instanceof Uint8Array ? base64(arg) : arg)
      );
      return;
    }
    switch (method) {
      case "chooseFiles":
        this.choose(args[0], args[1], args[2]);
        return;
      case "readFile":
        void this.read(args[0], args[1], args[2], args[3]);
        return;
      case "releaseFile":
        this.opened.delete(args[0]);
        return;
      case "saveFile":
        void this.save(args[0], args[1], args[2]);
        return;
      case "writeFile":
        void this.write(args[0], args[1], args[2], args[3]);
        return;
      case "finishFile":
        void this.finish(args[0], args[1]);
        return;
      case "cancelFile":
        void this.cancel(args[0]);
        return;
    }
  }
  /** Answers a call: a read the way the options say, and the rest as a `sparfile` event on the root. */
  answer(answer) {
    const id = answer["id"];
    const reads = typeof id === "number" ? this.reads.get(id) : void 0;
    if (typeof id === "number" && reads !== void 0) {
      if (reads > 1) {
        this.reads.set(id, reads - 1);
      } else {
        this.reads.delete(id);
      }
      if (this.options.answerRead !== void 0) {
        this.options.answerRead(JSON.stringify(answer));
        return;
      }
    }
    const event = new (this.root.ownerDocument.defaultView?.CustomEvent ?? CustomEvent)("sparfile", {
      detail: JSON.stringify(answer)
    });
    this.root.dispatchEvent(event);
  }
  /** Asks the user for files with a file input, which answers with what they chose, or none. */
  choose(id, types, multiple) {
    const document2 = this.root.ownerDocument;
    const input = document2.createElement("input");
    input.type = "file";
    input.multiple = multiple;
    const extensions = types.split(",").filter((type) => type !== "");
    if (extensions.length > 0) {
      input.accept = extensions.map((type) => `.${type}`).join(",");
    }
    let answered = false;
    const answer = (files) => {
      if (answered) {
        return;
      }
      answered = true;
      input.remove();
      this.answer({
        id,
        files: files.map((file) => {
          const handle = this.nextFile++;
          this.opened.set(handle, file);
          return { file: handle, name: file.name, size: file.size };
        })
      });
    };
    input.addEventListener("change", () => answer([...input.files ?? []]));
    input.addEventListener("cancel", () => answer([]));
    input.hidden = true;
    document2.body.append(input);
    input.click();
  }
  /** Reads a slice of an opened file, and answers with its bytes as base64. */
  async read(id, handle, offset, length) {
    const file = this.opened.get(handle);
    if (file === void 0) {
      this.answer({ id, error: "the file isn't open" });
      return;
    }
    try {
      const end = Math.min(file.size, offset + Math.min(length, MAX_READ));
      const bytes = new Uint8Array(await file.slice(offset, Math.max(offset, end)).arrayBuffer());
      this.answer({ id, bytes: base64(bytes) });
    } catch (error) {
      this.answer({ id, error: `${file.name} can't be read: ${String(error)}` });
    }
  }
  /**
   * Asks where to save: the browser's save picker, written as chunks come, where there is one; a
   * download at the end otherwise, which needs no answer from the user now.
   */
  async save(id, suggestedName, types) {
    const picker = this.root.ownerDocument.defaultView?.showSaveFilePicker;
    if (picker === void 0) {
      this.saves.set(id, { kind: "download", name: suggestedName || "download", chunks: [], written: 0 });
      this.answer({ id, name: suggestedName || "download" });
      return;
    }
    const extensions = types.split(",").filter((type) => type !== "");
    try {
      const handle = await picker({
        suggestedName,
        ...extensions.length === 0 ? {} : { types: [{ accept: { "application/octet-stream": extensions.map((type) => `.${type}`) } }] }
      });
      this.saves.set(id, { kind: "stream", writable: await handle.createWritable(), written: 0 });
      this.answer({ id, name: handle.name });
    } catch {
      this.answer({ id });
    }
  }
  /** Writes a chunk at `offset`: one that came before is taken once, and one out of order fails. */
  async write(id, save, offset, bytes) {
    const destination = this.saves.get(save);
    if (destination === void 0) {
      this.answer({ id, error: "the file isn't being saved" });
      return;
    }
    if (offset + bytes.length <= destination.written) {
      this.answer({ id });
      return;
    }
    if (offset !== destination.written) {
      this.answer({ id, error: `the file can't be written: a chunk at ${offset} came, at ${destination.written} was next` });
      return;
    }
    destination.written += bytes.length;
    try {
      if (destination.kind === "stream") {
        await destination.writable.write(bytes);
      } else {
        destination.chunks.push(bytes);
      }
      this.answer({ id });
    } catch (error) {
      this.answer({ id, error: `the file can't be written: ${String(error)}` });
    }
  }
  async finish(id, save) {
    const destination = this.saves.get(save);
    this.saves.delete(save);
    if (destination === void 0) {
      this.answer({ id, error: "the file isn't being saved" });
      return;
    }
    try {
      if (destination.kind === "stream") {
        await destination.writable.close();
      } else {
        download(this.root.ownerDocument, destination.name, destination.chunks);
      }
      this.answer({ id });
    } catch (error) {
      this.answer({ id, error: `the file can't be saved: ${String(error)}` });
    }
  }
  async cancel(save) {
    const destination = this.saves.get(save);
    this.saves.delete(save);
    if (destination?.kind === "stream") {
      await destination.writable.abort().catch(() => {
      });
    }
  }
};
function download(document2, name, chunks) {
  const window = document2.defaultView;
  if (window === null) {
    return;
  }
  const url = window.URL.createObjectURL(new window.Blob(chunks));
  const link = document2.createElement("a");
  link.href = url;
  link.download = name;
  link.hidden = true;
  document2.body.append(link);
  link.click();
  link.remove();
  window.setTimeout(() => window.URL.revokeObjectURL(url), 6e4);
}
function base64(bytes) {
  let binary = "";
  for (let index = 0; index < bytes.length; index += 32768) {
    binary += String.fromCharCode(...bytes.subarray(index, index + 32768));
  }
  return btoa(binary);
}

// src/openurl.ts
var OPENABLE = /* @__PURE__ */ new Set(["http:", "https:", "mailto:"]);
var PageURLs = class {
  root;
  options;
  /** The requests the desktop app hasn't answered yet. */
  pending = /* @__PURE__ */ new Set();
  constructor(root, options = {}) {
    this.root = root;
    this.options = options;
    if (options.host !== void 0) {
      options.host.answer = (answer) => {
        if (this.pending.delete(answer.id)) {
          this.answer(answer.id, answer.opened);
        }
      };
    }
  }
  /** Opens `address` if it may be, and answers whether it was. */
  call(id, address) {
    let url;
    try {
      url = new URL(address);
    } catch {
      this.answer(id, false);
      return;
    }
    if (!OPENABLE.has(url.protocol)) {
      this.answer(id, false);
      return;
    }
    const host = this.options.host;
    if (host !== void 0) {
      this.pending.add(id);
      host.open(id, url.href);
      return;
    }
    this.answer(id, this.openTab(url.href));
  }
  /** The page is going away: each request the desktop app hasn't answered is answered not opened. */
  close() {
    const unanswered = [...this.pending];
    this.pending.clear();
    for (const id of unanswered) {
      this.answer(id, false);
    }
  }
  /**
   * Opens a tab now, if the browser would let a page: its user activation must be live. A tab
   * opened with `noopener` gives the page nothing back, so there is no telling a popup blocker's
   * refusal from success: the activation is the gate, and a window that throws is a refusal.
   */
  openTab(href) {
    const window = this.root.ownerDocument.defaultView;
    if (window === null) {
      return false;
    }
    const activation = window.navigator.userActivation;
    if (activation !== void 0 && !activation.isActive) {
      return false;
    }
    try {
      window.open(href, "_blank", "noopener,noreferrer");
      return true;
    } catch {
      return false;
    }
  }
  /** Answers a request with a `sparopen` event on the root, after the frame that asked has been applied. */
  answer(id, opened) {
    const view = this.root.ownerDocument.defaultView;
    queueMicrotask(() => {
      const event = new (view?.CustomEvent ?? CustomEvent)("sparopen", { detail: JSON.stringify({ id, opened }) });
      this.root.dispatchEvent(event);
    });
  }
};

// src/motion.ts
function springTiming(duration, bounce) {
  if (!(duration > 0)) {
    return { duration: 0, easing: "linear" };
  }
  const stiffness = (2 * Math.PI / duration) ** 2;
  const damping = bounce >= 0 ? 4 * Math.PI * (1 - bounce) / duration : 4 * Math.PI / (duration * (1 + bounce));
  const step = 1 / 600;
  let position = 0;
  let velocity = 0;
  const samples = [0];
  let settled = 0;
  for (let time = step; time < duration * 5; time += step) {
    const acceleration = stiffness * (1 - position) - damping * velocity;
    velocity += acceleration * step;
    position += velocity * step;
    samples.push(position);
    if (Math.abs(1 - position) < 1e-3 && Math.abs(velocity) < 0.01) {
      settled += 1;
      if (settled > 6) {
        break;
      }
    } else {
      settled = 0;
    }
  }
  samples[samples.length - 1] = 1;
  const seconds2 = (samples.length - 1) * step;
  const points = Math.max(8, Math.min(80, Math.round(seconds2 * 60)));
  const values = [];
  for (let index = 0; index <= points; index++) {
    const sample = samples[Math.round(index / points * (samples.length - 1))] ?? 1;
    values.push(String(Math.round(sample * 1e4) / 1e4));
  }
  return { duration: Math.round(seconds2 * 1e3), easing: `linear(${values.join(", ")})` };
}
function relativeChange(before, after, parentBefore, parentAfter) {
  const carriedX = parentBefore && parentAfter ? parentAfter.x - parentBefore.x : 0;
  const carriedY = parentBefore && parentAfter ? parentAfter.y - parentBefore.y : 0;
  return {
    dx: before.x - (after.x - carriedX),
    dy: before.y - (after.y - carriedY),
    width: before.width,
    height: before.height
  };
}
function transitionEffects(attribute, entering) {
  if (attribute === null || attribute.trim() === "") {
    return ["opacity"];
  }
  const effects = [];
  for (const token of attribute.trim().split(/\s+/)) {
    if (token.startsWith("in:")) {
      if (entering) effects.push(token.slice(3));
    } else if (token.startsWith("out:")) {
      if (!entering) effects.push(token.slice(4));
    } else {
      effects.push(token);
    }
  }
  return effects;
}
function hiddenKeyframe(effects, rightToLeft) {
  const transforms = [];
  let opacity;
  for (const effect of effects) {
    switch (effect) {
      case "opacity":
        opacity = 0;
        break;
      case "scale":
        transforms.push("scale(0.85)");
        opacity = 0;
        break;
      case "move-top":
        transforms.push("translateY(-100%)");
        break;
      case "move-bottom":
        transforms.push("translateY(100%)");
        break;
      case "move-leading":
        transforms.push(`translateX(${rightToLeft ? "" : "-"}100%)`);
        break;
      case "move-trailing":
        transforms.push(`translateX(${rightToLeft ? "-" : ""}100%)`);
        break;
      default:
        break;
    }
  }
  if (transforms.length === 0 && opacity === void 0) {
    return null;
  }
  const frame = {};
  if (transforms.length > 0) {
    frame["transform"] = transforms.join(" ");
  }
  if (opacity !== void 0) {
    frame["opacity"] = opacity;
  }
  return frame;
}
var MEASURE_LIMIT = 2e3;
var OUT_OF_FLOW = ["position", "left", "top", "width", "height", "margin", "pointer-events", "z-index"];
var Motion = class {
  host;
  window;
  /** The open segment's timing, or `null` outside one. */
  current = null;
  /** Elements measured this frame, before the segments' changes. */
  measured = /* @__PURE__ */ new Map();
  /** Elements that enter this frame, with their timing. */
  entering = /* @__PURE__ */ new Map();
  /** Elements created this frame: a child inserted into one enters with it, not on its own. */
  created = /* @__PURE__ */ new Set();
  leaving = /* @__PURE__ */ new Map();
  /** Leaving elements that come back this frame. */
  returning = /* @__PURE__ */ new Map();
  /** Elements the page reports left, sent together. */
  leftQueue = [];
  /** Every animation of ours that hasn't ended. */
  running = /* @__PURE__ */ new Set();
  /** Our running move and resize animations, by element, so a new one replaces them. */
  moves = /* @__PURE__ */ new WeakMap();
  document;
  /** Finishes every animation when the page is hidden. */
  visibilityListener = () => {
    if (this.document.visibilityState === "hidden") {
      this.finishAll();
    }
  };
  constructor(host, root) {
    this.host = host;
    this.document = root.ownerDocument;
    this.window = root.ownerDocument.defaultView ?? null;
    this.document.addEventListener?.("visibilitychange", this.visibilityListener);
  }
  /** Stops listening; the session is over. */
  close() {
    this.document.removeEventListener?.("visibilitychange", this.visibilityListener);
  }
  /**
   * Whether changes animate: the page can animate, the user hasn't asked for less motion, and
   * the page is showing. A hidden page's animation clock stands still, so an exit there would
   * never end, and nobody would see it anyway.
   */
  get animates() {
    const window = this.window;
    if (!window || typeof window.Element?.prototype?.animate !== "function") {
      return false;
    }
    if (this.document.visibilityState === "hidden") {
      return false;
    }
    return !window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
  }
  /** Ends every animation of ours at once, so leaving elements are reported left. */
  finishAll() {
    for (const animation of [...this.running]) {
      animation.finish();
    }
  }
  /** Plays keyframes on an element, keeping the animation until it ends. */
  play(element, keyframes, options) {
    const animation = element.animate(keyframes, options);
    this.running.add(animation);
    const done = () => this.running.delete(animation);
    animation.addEventListener("finish", done);
    animation.addEventListener("cancel", done);
    return animation;
  }
  /** `create`: notes an element made this frame. */
  noteCreated(element) {
    this.created.add(element);
  }
  /**
   * `animate`: opens a segment over `scope`, whose Swift-made elements are `elements`, or ends
   * the open one when `scope` is `null`.
   */
  segment(scope, elements, spring) {
    if (scope === null || !this.animates) {
      this.current = null;
      return;
    }
    const timing = this.timing(spring, scope);
    this.current = timing;
    const list = elements();
    if (list.length > MEASURE_LIMIT) {
      return;
    }
    for (const { element, parent } of list) {
      if (!this.measured.has(element) && !this.created.has(element)) {
        this.measured.set(element, { box: boxOf(element), timing, parent });
      }
    }
  }
  /** `insert`: an element made this frame enters; a leaving one comes back. */
  inserted(element, parent) {
    if (this.leaving.has(element)) {
      this.returning.set(element, this.current);
      return;
    }
    if (this.current !== null && this.created.has(element) && !this.created.has(parent)) {
      this.entering.set(element, this.current);
    }
  }
  /** `leave`: the element starts leaving, in the open segment's spring or the tokens'. */
  leave(element, node) {
    if (this.leaving.has(element)) {
      this.returning.delete(element);
      return;
    }
    const measured = this.measured.get(element);
    const record2 = {
      node,
      box: this.animates ? measured?.box ?? boxOf(element) : null,
      saved: null,
      animation: null,
      started: false
    };
    this.leaving.set(element, record2);
    this.returning.delete(element);
    if (this.current !== null) {
      this.exitTiming.set(element, this.current);
    }
    element.setAttribute("inert", "");
    element.setAttribute("aria-hidden", "true");
    if (!this.animates) {
      element.style?.setProperty("display", "none");
      this.queueLeft(node);
    }
  }
  /** `remove` or a removed ancestor: the element is gone. */
  forget(element) {
    const record2 = this.leaving.get(element);
    if (record2) {
      record2.animation?.cancel();
      this.leaving.delete(element);
    }
    this.returning.delete(element);
    this.entering.delete(element);
  }
  /** The frame's ops are applied: animate what the segments changed. */
  finishFrame() {
    this.current = null;
    try {
      this.settle();
    } finally {
      this.measured.clear();
      this.entering.clear();
      this.created.clear();
      this.returning.clear();
    }
  }
  settle() {
    for (const [element, timing] of this.returning) {
      this.comeBack(element, timing);
    }
    const starting = [...this.leaving].filter(([, record2]) => !record2.started);
    if (this.measured.size === 0 && this.entering.size === 0 && starting.length === 0) {
      return;
    }
    for (const [element, record2] of starting) {
      this.takeOutOfFlow(element, record2);
    }
    for (const element of this.measured.keys()) {
      this.moves.get(element)?.cancel();
    }
    const after = /* @__PURE__ */ new Map();
    for (const element of this.measured.keys()) {
      if (element.isConnected && !this.leaving.has(element)) {
        after.set(element, boxOf(element));
      }
    }
    for (const [element, { box, timing, parent }] of this.measured) {
      const now = after.get(element);
      if (now) {
        this.flip(element, box, now, parent ? this.measured.get(parent)?.box : void 0, parent ? after.get(parent) : void 0, timing);
      }
    }
    for (const [element, timing] of this.entering) {
      if (element.isConnected) {
        this.enter(element, timing);
      }
    }
    for (const [element, record2] of starting) {
      this.exit(element, record2);
    }
  }
  flip(element, before, after, parentBefore, parentAfter, timing) {
    if (timing.duration === 0 || isEmpty2(before) || isEmpty2(after)) {
      return;
    }
    const change = relativeChange(before, after, parentBefore, parentAfter);
    const moved = Math.abs(change.dx) >= 0.5 || Math.abs(change.dy) >= 0.5;
    const resized = Math.abs(before.width - after.width) >= 0.5 || Math.abs(before.height - after.height) >= 0.5;
    if (!moved && !resized) {
      return;
    }
    const from = {};
    const to = {};
    if (moved) {
      from["transform"] = `translate(${round(change.dx)}px, ${round(change.dy)}px)`;
      to["transform"] = "translate(0px, 0px)";
      from["composite"] = "add";
      to["composite"] = "add";
    }
    if (resized) {
      const style = this.window?.getComputedStyle(element);
      const inset = style?.boxSizing === "border-box" ? { x: 0, y: 0 } : edges(style);
      from["width"] = `${round(before.width - inset.x)}px`;
      from["height"] = `${round(before.height - inset.y)}px`;
      to["width"] = `${round(after.width - inset.x)}px`;
      to["height"] = `${round(after.height - inset.y)}px`;
      from["overflow"] = "clip";
      to["overflow"] = "clip";
    }
    const animation = this.play(element, [from, to], { duration: timing.duration, easing: timing.easing });
    this.moves.set(element, animation);
    animation.addEventListener("finish", () => {
      if (this.moves.get(element) === animation) {
        this.moves.delete(element);
      }
    });
  }
  enter(element, timing) {
    const hidden = hiddenKeyframe(transitionEffects(element.getAttribute("data-spar-transition"), true), this.isRightToLeft(element));
    if (hidden === null || timing.duration === 0) {
      return;
    }
    this.play(element, [hidden, {}], {
      duration: timing.duration,
      easing: timing.easing
    });
  }
  takeOutOfFlow(element, record2) {
    const html = element;
    if (record2.box === null || !html.style) {
      return;
    }
    record2.saved = new Map(OUT_OF_FLOW.map((name) => [name, html.style.getPropertyValue(name)]));
    html.style.setProperty("position", "absolute");
    html.style.setProperty("margin", "0");
    html.style.setProperty("pointer-events", "none");
    html.style.setProperty("width", `${record2.box.width}px`);
    html.style.setProperty("height", `${record2.box.height}px`);
    const container = html.offsetParent ?? element.ownerDocument.documentElement;
    const origin = boxOf(container);
    const left = record2.box.x - origin.x - container.clientLeft + container.scrollLeft;
    const top = record2.box.y - origin.y - container.clientTop + container.scrollTop;
    html.style.setProperty("left", `${round(left)}px`);
    html.style.setProperty("top", `${round(top)}px`);
  }
  exit(element, record2) {
    record2.started = true;
    if (record2.box === null) {
      return;
    }
    const timing = this.timing({ duration: null, bounce: null }, element, this.exitTiming.get(element));
    const hidden = hiddenKeyframe(transitionEffects(element.getAttribute("data-spar-transition"), false), this.isRightToLeft(element));
    if (hidden === null || timing.duration === 0) {
      this.queueLeft(record2.node);
      return;
    }
    const animation = this.play(element, [{}, hidden], { duration: timing.duration, easing: timing.easing, fill: "forwards" });
    record2.animation = animation;
    animation.finished.then(
      () => {
        if (this.leaving.get(element) === record2 && animation.playbackRate > 0) {
          this.queueLeft(record2.node);
        }
      },
      // Cancelled: it came back, or it was removed.
      () => {
      }
    );
  }
  /** The timing each leaving element was given by the segment it left in. */
  exitTiming = /* @__PURE__ */ new WeakMap();
  comeBack(element, timing) {
    const record2 = this.leaving.get(element);
    if (!record2) {
      return;
    }
    this.leaving.delete(element);
    element.removeAttribute("inert");
    element.removeAttribute("aria-hidden");
    const html = element;
    html.style?.removeProperty("display");
    const box = record2.started && record2.box ? boxOf(element) : record2.box;
    if (record2.saved) {
      for (const [name, value] of record2.saved) {
        if (value === "") {
          html.style.removeProperty(name);
        } else {
          html.style.setProperty(name, value);
        }
      }
    }
    const animation = record2.animation;
    if (animation && timing !== null) {
      animation.updatePlaybackRate(-1);
      animation.addEventListener("finish", () => animation.cancel(), { once: true });
    } else {
      animation?.cancel();
    }
    if (box && timing !== null && !this.measured.has(element)) {
      this.measured.set(element, { box, timing, parent: element.parentElement });
    }
  }
  queueLeft(node) {
    if (this.leftQueue.length === 0) {
      queueMicrotask(() => {
        const nodes = this.leftQueue;
        this.leftQueue = [];
        if (nodes.length > 0) {
          this.host.send(JSON.stringify({ t: "left", nodes }));
        }
      });
    }
    this.leftQueue.push(node);
  }
  timing(spring, element, fallback) {
    if (spring.duration === null && spring.bounce === null && fallback) {
      return fallback;
    }
    const style = this.window?.getComputedStyle(element.ownerDocument.documentElement);
    const duration = spring.duration ?? seconds(style?.getPropertyValue("--spar-motion-spring-duration"), 0.4);
    const bounce = spring.bounce ?? (Number.parseFloat(style?.getPropertyValue("--spar-motion-spring-bounce") ?? "") || 0);
    return springTiming(duration, bounce);
  }
  isRightToLeft(element) {
    return this.window?.getComputedStyle(element).direction === "rtl";
  }
};
function boxOf(element) {
  const rect = element.getBoundingClientRect?.();
  return rect ? { x: rect.left, y: rect.top, width: rect.width, height: rect.height } : { x: 0, y: 0, width: 0, height: 0 };
}
function isEmpty2(box) {
  return box.width === 0 && box.height === 0;
}
function edges(style) {
  if (!style) {
    return { x: 0, y: 0 };
  }
  const px = (name) => Number.parseFloat(style.getPropertyValue(name)) || 0;
  return {
    x: px("padding-left") + px("padding-right") + px("border-left-width") + px("border-right-width"),
    y: px("padding-top") + px("padding-bottom") + px("border-top-width") + px("border-bottom-width")
  };
}
function seconds(token, fallback) {
  const text = token?.trim() ?? "";
  const value = Number.parseFloat(text);
  if (!Number.isFinite(value)) {
    return fallback;
  }
  return text.endsWith("ms") ? value / 1e3 : value;
}
function round(value) {
  return Math.round(value * 100) / 100;
}

// src/overlay.ts
var NAMES = {
  "spar-root": "root",
  "spar-vstack": "VStack",
  "spar-hstack": "HStack",
  "spar-text": "Text",
  "spar-button": "Button",
  "spar-toggle": "Toggle",
  "spar-textfield": "TextField",
  "spar-texteditor": "TextEditor",
  "spar-spacer": "Spacer",
  "spar-divider": "Divider",
  "spar-padding": "padding",
  "spar-frame": "frame",
  "spar-split": "NavigationSplitView",
  "spar-split-sidebar": "sidebar",
  "spar-split-detail": "detail",
  "spar-measured": "SizeReader",
  "spar-sheet": "sheet",
  "spar-alert": "alert"
};
function describe(element) {
  const classes = [...element.classList];
  const name = classes.map((each) => NAMES[each]).find((each) => each !== void 0) ?? element.localName;
  const rect = element.getBoundingClientRect();
  const size = `${Math.round(rect.width)}\xD7${Math.round(rect.height)}`;
  const parent = element.parentElement;
  let offered = "\u2014";
  if (parent !== null) {
    const style = getComputedStyle(parent);
    const width = parent.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
    const height = parent.clientHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom);
    offered = `${Math.round(width)}\xD7${Math.round(height)}`;
  }
  const fillsWidth = classes.includes("spar-fill-h");
  const fillsHeight = classes.includes("spar-fill-v");
  const fills = fillsWidth && fillsHeight ? "both" : fillsWidth ? "width" : fillsHeight ? "height" : "\u2014";
  const compresses = classes.includes("spar-compress-h") ? " \xB7 compresses width" : "";
  return `${name} ${size} \xB7 offered ${offered} \xB7 fills ${fills}${compresses}`;
}
var LayoutOverlay = class {
  root;
  layer;
  canvas;
  highlight;
  label;
  pointer = null;
  frame = 0;
  onPointer = (event) => {
    this.pointer = { x: event.clientX, y: event.clientY };
  };
  onLeave = () => {
    this.pointer = null;
  };
  constructor(root) {
    this.root = root;
    const document2 = root.ownerDocument;
    this.layer = document2.createElement("div");
    this.layer.className = "spar-layout-overlay";
    this.layer.setAttribute("aria-hidden", "true");
    this.canvas = document2.createElement("canvas");
    this.highlight = document2.createElement("div");
    this.highlight.className = "spar-layout-overlay-highlight";
    this.label = document2.createElement("div");
    this.label.className = "spar-layout-overlay-label";
    this.layer.append(this.canvas, this.highlight, this.label);
    document2.body.append(this.layer);
    document2.addEventListener("pointermove", this.onPointer, { capture: true, passive: true });
    document2.documentElement.addEventListener("pointerleave", this.onLeave);
    this.draw();
  }
  /** Removes the overlay and stops drawing. */
  remove() {
    cancelAnimationFrame(this.frame);
    const document2 = this.root.ownerDocument;
    document2.removeEventListener("pointermove", this.onPointer, { capture: true });
    document2.documentElement.removeEventListener("pointerleave", this.onLeave);
    this.layer.remove();
  }
  /** Redraws every frame while shown, so it follows layout, scrolling and resizing. */
  draw() {
    const view = this.root.ownerDocument.defaultView;
    if (view === null) {
      return;
    }
    const ratio = view.devicePixelRatio;
    const width = view.innerWidth;
    const height = view.innerHeight;
    if (this.canvas.width !== width * ratio || this.canvas.height !== height * ratio) {
      this.canvas.width = width * ratio;
      this.canvas.height = height * ratio;
    }
    const context = this.canvas.getContext("2d");
    if (context !== null) {
      context.setTransform(ratio, 0, 0, ratio, 0, 0);
      context.clearRect(0, 0, width, height);
      context.strokeStyle = getComputedStyle(this.layer).color;
      context.lineWidth = 1;
      for (const element of this.root.querySelectorAll("[class*='spar-']")) {
        const rect = element.getBoundingClientRect();
        if (rect.width > 0 || rect.height > 0) {
          context.strokeRect(rect.x + 0.5, rect.y + 0.5, Math.max(rect.width - 1, 0), Math.max(rect.height - 1, 0));
        }
      }
    }
    this.showHovered();
    this.frame = view.requestAnimationFrame(() => this.draw());
  }
  showHovered() {
    const hit = this.pointer === null ? null : this.root.ownerDocument.elementFromPoint(this.pointer.x, this.pointer.y);
    const element = hit?.closest("[class*='spar-']") ?? null;
    if (element === null || !this.root.contains(element) || element === this.root) {
      this.highlight.hidden = true;
      this.label.hidden = true;
      return;
    }
    const rect = element.getBoundingClientRect();
    Object.assign(this.highlight.style, {
      left: `${rect.x}px`,
      top: `${rect.y}px`,
      width: `${rect.width}px`,
      height: `${rect.height}px`
    });
    this.highlight.hidden = false;
    this.label.textContent = describe(element);
    this.label.hidden = false;
    const above = rect.y - this.label.offsetHeight;
    Object.assign(this.label.style, {
      left: `${Math.max(rect.x, 0)}px`,
      top: `${above >= 0 ? above : rect.bottom}px`
    });
  }
};

// src/registry.ts
var PluginRegistry = class {
  modules;
  importModule;
  loading = /* @__PURE__ */ new Map();
  /**
   * @param modules The module URL of each plugin's renderer, by namespace.
   * @param importModule Loads a module; `import()` by default.
   */
  constructor(modules = {}, importModule = (url) => import(
    /* @vite-ignore */
    url
  )) {
    this.modules = new Map(Object.entries(modules));
    this.importModule = importModule;
  }
  /** The namespaces announced in the `hello` message: the plugins this page can load. */
  get namespaces() {
    return [...this.modules.keys()].sort();
  }
  /** Whether a namespace has a renderer. */
  has(namespace) {
    return this.modules.has(namespace);
  }
  /**
   * Loads a namespace's renderer, once; later calls get the same promise. It rejects with the
   * reason if the module can't be loaded.
   */
  load(namespace) {
    let pending = this.loading.get(namespace);
    if (pending === void 0) {
      const url = this.modules.get(namespace);
      pending = url === void 0 ? Promise.reject(new Error(`no renderer for plugin ${JSON.stringify(namespace)}`)) : this.importModule(url).then(() => void 0);
      this.loading.set(namespace, pending);
    }
    return pending;
  }
};
function pluginTag(kind) {
  return `spar-${kind.replace("/", "-")}`;
}

// src/pdf.ts
var PDF_TYPE = "application/pdf";
var PDF_ATTRIBUTE = "data-spar-pdf";
var PDF_FRAME_CLASS = "spar-pdf-frame";
function pdfPage(value) {
  if (value === null || !/^[0-9]+$/.test(value)) {
    return null;
  }
  const page = Number(value);
  return Number.isSafeInteger(page) && page >= 1 ? page : null;
}
function pdfFrameURL(url, page) {
  return page === null ? url : `${url}#page=${page}`;
}
var PDFViewers = class {
  document;
  viewers = /* @__PURE__ */ new Map();
  constructor(root) {
    this.document = root.ownerDocument;
  }
  /**
   * Takes a chunk of an element's document: `offset` 0 starts a document, replacing one that was
   * arriving, and the chunk that brings `offset` plus its length to `total` completes it. A chunk
   * that doesn't follow the last one drops what has arrived, since the sender never does that.
   */
  load(element, offset, total, bytes) {
    if (total === 0) {
      this.clear(element);
      return;
    }
    let viewer = this.viewers.get(element);
    if (viewer === void 0) {
      viewer = { chunks: [], received: 0, total: 0, url: null, frame: null };
      this.viewers.set(element, viewer);
    }
    if (offset === 0) {
      viewer.chunks = [];
      viewer.received = 0;
    } else if (offset !== viewer.received) {
      viewer.chunks = [];
      viewer.received = 0;
      return;
    }
    viewer.total = total;
    viewer.chunks.push(bytes.slice());
    viewer.received += bytes.length;
    if (viewer.received < total) {
      return;
    }
    const view = this.document.defaultView ?? {};
    const Make = view.Blob ?? Blob;
    const urls = view.URL ?? URL;
    const url = urls.createObjectURL(new Make(viewer.chunks, { type: PDF_TYPE }));
    viewer.chunks = [];
    const old = viewer.url;
    viewer.url = url;
    this.show(element, viewer);
    if (old !== null) {
      urls.revokeObjectURL(old);
    }
  }
  /** The element's page attribute changed: the frame goes to the page, with no new bytes. */
  page(element) {
    const viewer = this.viewers.get(element);
    if (viewer === void 0 || viewer.url === null) {
      return;
    }
    const wanted = pdfFrameURL(viewer.url, pdfPage(element.getAttribute(PDF_ATTRIBUTE)));
    if (viewer.frame?.getAttribute("src") === wanted) {
      return;
    }
    this.show(element, viewer);
  }
  /** Takes an element's document away, leaving it empty, as Swift does when the new one can't be shown. */
  clear(element) {
    const viewer = this.viewers.get(element);
    if (viewer === void 0) {
      return;
    }
    viewer.chunks = [];
    viewer.received = 0;
    viewer.frame?.remove();
    viewer.frame = null;
    this.revoke(viewer.url);
    viewer.url = null;
  }
  /** Revokes an element's document, as the element goes. */
  forget(element) {
    const viewer = this.viewers.get(element);
    if (viewer === void 0) {
      return;
    }
    this.viewers.delete(element);
    viewer.frame?.remove();
    this.revoke(viewer.url);
  }
  /** Revokes every document, as the session ends. */
  close() {
    for (const element of [...this.viewers.keys()]) {
      this.forget(element);
    }
  }
  /**
   * Puts a new frame in the element, showing the document at the page. A frame is made anew for
   * every move, since a viewer doesn't reliably follow a change of the fragment alone, and the
   * old one goes in the same step.
   */
  show(element, viewer) {
    if (viewer.url === null) {
      return;
    }
    const frame = this.document.createElement("iframe");
    frame.setAttribute("class", PDF_FRAME_CLASS);
    frame.setAttribute("title", "PDF document");
    frame.setAttribute("src", pdfFrameURL(viewer.url, pdfPage(element.getAttribute(PDF_ATTRIBUTE))));
    viewer.frame?.remove();
    element.append(frame);
    viewer.frame = frame;
  }
  revoke(url) {
    if (url === null) {
      return;
    }
    const view = this.document.defaultView ?? {};
    (view.URL ?? URL).revokeObjectURL(url);
  }
};

// src/scrollposition.ts
var SCROLLER = ".spar-scroll[data-spar-scroll-position]";
var TARGET2 = "[data-spar-scroll-target]";
var POSITION = "data-spar-scroll-position";
var KEY = "data-spar-scroll-target";
var TOLERANCE2 = 0.5;
function anchorLine(start2, end, fraction) {
  const clamped = Number.isFinite(fraction) ? Math.min(Math.max(fraction, 0), 1) : 0;
  const line = start2 + clamped * (end - start2);
  return end - start2 > 1 ? Math.min(line, end - 1) : line;
}
function targetAtAnchor(targets, line) {
  const probe = line + TOLERANCE2;
  let before = "";
  let at = "";
  for (const target of targets) {
    if (target.start <= probe && probe < target.end) {
      at = target.key;
    } else if (target.end <= probe) {
      before = target.key;
    }
  }
  return at !== "" ? at : before;
}
function parseAnchor(value) {
  const parts = (value ?? "").trim().split(/\s+/).map(Number.parseFloat);
  const read = (part) => part !== void 0 && Number.isFinite(part) ? Math.min(Math.max(part, 0), 1) : 0;
  return [read(parts[0]), read(parts[1])];
}
function isElement12(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
var ScrollPositions = class {
  root;
  listener;
  mutations;
  resizes;
  /** The key each scroll view last reported. */
  reported = /* @__PURE__ */ new WeakMap();
  /** The scroll views whose size is watched. */
  watched = /* @__PURE__ */ new WeakSet();
  /** The scroll views that wait for a frame to be checked. */
  pending = /* @__PURE__ */ new Set();
  closed = false;
  constructor(root) {
    this.root = root;
    this.listener = (event) => {
      const target = event.target;
      if (isElement12(target) && target.matches(SCROLLER)) {
        this.schedule(target);
      }
    };
    root.addEventListener("scroll", this.listener, true);
    const view = this.view(root);
    if (view?.MutationObserver !== void 0) {
      this.mutations = new view.MutationObserver((records) => this.mutated(records));
      this.mutations.observe(root, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: [POSITION, KEY, "class"]
      });
    }
    this.scan(root);
  }
  /** Stops watching, as the session closes. */
  close() {
    this.closed = true;
    this.root.removeEventListener("scroll", this.listener, true);
    this.mutations?.disconnect();
    this.mutations = void 0;
    this.resizes?.disconnect();
    this.resizes = void 0;
    this.pending.clear();
  }
  view(element) {
    return element.ownerDocument.defaultView ?? null;
  }
  /** Finds the scroll views at or below `element`, and checks each. */
  scan(element) {
    if (element.matches?.(SCROLLER)) {
      this.watch(element);
    }
    for (const scroller of Array.from(element.querySelectorAll?.(SCROLLER) ?? [])) {
      this.watch(scroller);
    }
  }
  /** Begins to watch a scroll view's size, and checks it, which reports it the first time. */
  watch(scroller) {
    if (!this.watched.has(scroller)) {
      this.watched.add(scroller);
      const view = this.view(scroller);
      if (view?.ResizeObserver !== void 0) {
        this.resizes ??= new view.ResizeObserver((entries) => {
          for (const entry of entries) {
            const owner = entry.target.closest(SCROLLER);
            if (owner !== null) {
              this.schedule(owner);
            }
          }
        });
        this.resizes.observe(scroller);
        const content = scroller.firstElementChild;
        if (content !== null) {
          this.resizes.observe(content);
        }
      }
    }
    this.schedule(scroller);
  }
  mutated(records) {
    if (this.closed) {
      return;
    }
    for (const record2 of records) {
      const target = record2.target;
      if (!isElement12(target)) {
        const owner2 = target.parentElement?.closest(SCROLLER);
        if (owner2) {
          this.schedule(owner2);
        }
        continue;
      }
      if (record2.type === "attributes" && record2.attributeName === "class" && !target.matches(`${SCROLLER}, ${TARGET2}`)) {
        continue;
      }
      for (const added of Array.from(record2.addedNodes)) {
        if (isElement12(added)) {
          this.scan(added);
        }
      }
      const owner = target.closest(SCROLLER);
      if (owner !== null) {
        this.schedule(owner);
      }
    }
  }
  /**
   * Swift scrolled a scroll view to a place it asked for: forgets what was last reported, so the
   * next check reports the target at the anchor whatever it is. A target that cannot reach the
   * anchor leaves the page where the last report said, and Swift's binding holds the target it
   * asked for until told otherwise. Does nothing for a scroll view with no position.
   */
  requested(scroller) {
    if (typeof scroller.matches === "function" && scroller.matches(SCROLLER)) {
      this.reported.delete(scroller);
      this.schedule(scroller);
    }
  }
  /** Checks a scroll view in the next animation frame, once however many times it is asked. */
  schedule(scroller) {
    if (this.closed || this.pending.has(scroller)) {
      return;
    }
    this.pending.add(scroller);
    const view = this.view(scroller);
    const run = () => {
      this.pending.delete(scroller);
      if (!this.closed) {
        this.check(scroller);
      }
    };
    if (view === null) {
      queueMicrotask(run);
    } else {
      view.requestAnimationFrame(run);
    }
  }
  /** Reports the target at the scroll view's anchor when it is not the one last reported. */
  check(scroller) {
    if (!scroller.isConnected || !scroller.matches(SCROLLER)) {
      return;
    }
    const key = this.targetAt(scroller);
    if (this.reported.get(scroller) === key) {
      return;
    }
    this.reported.set(scroller, key);
    const Custom = scroller.ownerDocument.defaultView?.CustomEvent ?? CustomEvent;
    scroller.dispatchEvent(new Custom("spar-scrollposition", { detail: key }));
  }
  /** The key of the target at the anchor now, or `""`. */
  targetAt(scroller) {
    const [across, down] = parseAnchor(scroller.getAttribute(POSITION));
    const classes = (scroller.getAttribute("class") ?? "").split(/\s+/);
    const alongInline = classes.includes("spar-scroll-x") && !classes.includes("spar-scroll-y");
    const port = scrollPort(scroller, this.view(scroller));
    const line = alongInline ? anchorLine(port.left, port.right, across) : anchorLine(port.top, port.bottom, down);
    const extents = [];
    for (const target of Array.from(scroller.querySelectorAll(TARGET2))) {
      if (target.parentElement?.closest(".spar-scroll") !== scroller) {
        continue;
      }
      if (target.getClientRects().length === 0) {
        continue;
      }
      const box = target.getBoundingClientRect();
      extents.push({
        key: target.getAttribute(KEY) ?? "",
        start: alongInline ? box.left : box.top,
        end: alongInline ? box.right : box.bottom
      });
    }
    return targetAtAnchor(extents, line);
  }
};

// src/taps.ts
var TAP = "data-spar-tap";
var CONTROLS2 = /* @__PURE__ */ new Set(["button", "a", "input", "select", "textarea", "summary", "dialog", "option"]);
var CONTROL_ROLES2 = /* @__PURE__ */ new Set([
  "button",
  "link",
  "checkbox",
  "radio",
  "switch",
  "tab",
  "option",
  "menuitem",
  "menuitemcheckbox",
  "menuitemradio",
  "slider",
  "spinbutton",
  "textbox",
  "searchbox",
  "combobox",
  "menu",
  "menubar",
  "listbox",
  "dialog",
  "alertdialog"
]);
function isControl2(element) {
  if (CONTROLS2.has(element.localName)) {
    return true;
  }
  if (element.localName === "label") {
    return (element.control ?? null) !== null;
  }
  if (element.hasAttribute("popover")) {
    return true;
  }
  const editable = element.getAttribute("contenteditable");
  if (editable !== null && editable !== "false") {
    return true;
  }
  const role = element.getAttribute("role");
  return role !== null && CONTROL_ROLES2.has(role);
}
function tapTarget(target, root, count, heard) {
  if (count < 1) {
    return null;
  }
  const wanted = String(count);
  for (let element = target; element !== null && element !== root; element = element.parentElement) {
    const counts = element.getAttribute(TAP);
    if (counts !== null) {
      if (counts.split(" ").includes(wanted)) {
        return element;
      }
      continue;
    }
    if (isControl2(element) || heard(element)) {
      return null;
    }
  }
  return null;
}
function isElement13(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
var Taps = class {
  root;
  heard;
  listener;
  /** `heard` says whether Swift listens for clicks on an element. */
  constructor(root, heard) {
    this.root = root;
    this.heard = heard;
    this.listener = (event) => this.click(event);
    root.addEventListener("click", this.listener);
  }
  /** Removes the listener, as the session closes. */
  close() {
    this.root.removeEventListener("click", this.listener);
  }
  click(event) {
    if (event.button !== 0 || !isElement13(event.target)) {
      return;
    }
    const tapped = tapTarget(
      event.target,
      this.root,
      event.detail,
      (element) => this.heard(element)
    );
    if (tapped === null) {
      return;
    }
    const view = this.root.ownerDocument.defaultView;
    const Custom = view?.CustomEvent ?? CustomEvent;
    tapped.dispatchEvent(new Custom("spar-tap", { detail: String(event.detail) }));
  }
};

// src/textlinks.ts
var MARKED = "[data-spar-link]";
function isElement14(target) {
  return typeof target === "object" && target !== null && target.nodeType === 1;
}
var TextLinks = class {
  root;
  click;
  keydown;
  constructor(root) {
    this.root = root;
    this.click = (event) => {
      if (this.marked(event.target) !== null) {
        event.preventDefault();
      }
    };
    this.keydown = (event) => {
      const keyboard = event;
      if (keyboard.key !== "Enter" || keyboard.isComposing || keyboard.defaultPrevented) {
        return;
      }
      const link = this.marked(keyboard.target);
      if (link === null || link.hasAttribute("href")) {
        return;
      }
      keyboard.preventDefault();
      link.click();
    };
    root.addEventListener("click", this.click, true);
    root.addEventListener("auxclick", this.click, true);
    root.addEventListener("keydown", this.keydown, true);
  }
  /** Removes the listeners, as the session closes. */
  close() {
    this.root.removeEventListener("click", this.click, true);
    this.root.removeEventListener("auxclick", this.click, true);
    this.root.removeEventListener("keydown", this.keydown, true);
  }
  /** The marked link a target is in, inside the root. */
  marked(target) {
    if (!isElement14(target)) {
      return null;
    }
    const link = target.closest(MARKED);
    return link !== null && this.root.contains(link) ? link : null;
  }
};

// src/apply.ts
var ROOT_NODE = 1;
var SVG_NAMESPACE = "http://www.w3.org/2000/svg";
var HTML_KIND = /^[a-z][a-z0-9-]*$/;
var SVG_KIND = /^svg:[a-zA-Z][a-zA-Z0-9-]*$/;
var PLUGIN_KIND = /^([a-z][a-z0-9-]*)\/[a-z][a-z0-9-]*$/;
var FORBIDDEN_KINDS = /* @__PURE__ */ new Set(["script", "iframe", "object", "embed", "base", "link", "meta", "style"]);
var ATTRIBUTE_NAME = /^[A-Za-z_:][-A-Za-z0-9_:.]*$/;
var PROPERTY_NAME = /^[A-Za-z_$][A-Za-z0-9_$]*$/;
var FORBIDDEN_PROPERTIES = /* @__PURE__ */ new Set(["innerhtml", "outerhtml", "srcdoc"]);
var URL_NAMES = /* @__PURE__ */ new Set(["href", "xlink:href", "src", "action", "formaction"]);
var METHODS = /* @__PURE__ */ new Set([
  "focus",
  "blur",
  "scrollIntoView",
  "select",
  "pushHistory",
  "replaceHistory",
  "showModal",
  "close",
  "showPopover",
  "hidePopover"
]);
var SLIDER_PROPS = /* @__PURE__ */ new Set(["type", "min", "max", "step", ".value"]);
var FOCUSABLE3 = "button, input, textarea, select, a[href], [tabindex]";
var DIALOG_METHODS = /* @__PURE__ */ new Set(["showModal", "close"]);
var POPOVER_METHODS = /* @__PURE__ */ new Set(["showPopover", "hidePopover"]);
var ROOT_METHODS = /* @__PURE__ */ new Set(["pushHistory", "replaceHistory"]);
var FILE_METHODS = new Set(Object.keys(FILE_CALLS));
var OPEN_URL_METHOD = "openURL";
var PDF_METHOD = "loadPDF";
var EMIT_METHOD = "emitEvent";
var TEXT_INPUT_KINDS = /* @__PURE__ */ new Set(["input", "textarea"]);
var TEXT_KIND = "#text";
var ROOT_KIND = "#root";
function shortcutName(event) {
  const parts = [];
  if (event.altKey) parts.push("alt");
  if (event.ctrlKey) parts.push("ctrl");
  if (event.metaKey) parts.push("meta");
  if (event.shiftKey) parts.push("shift");
  const physical = event.altKey ? /^(?:Key([A-Z])|Digit([0-9]))$/.exec(event.code ?? "") : null;
  const key = physical ? (physical[1] ?? physical[2] ?? "").toLowerCase() : event.key;
  parts.push(key === " " ? "space" : key.toLowerCase());
  return parts.join("+");
}
function isListedShortcut(root, event) {
  const listed = (root.getAttribute("data-spar-shortcuts") ?? "").split(" ");
  return listed.includes(shortcutName(event));
}
var EDITING_KEYS = /* @__PURE__ */ new Set(["a", "c", "v", "x", "z", "y"]);
function fieldKeepsKey(event) {
  const target = event.target;
  const isTextField = target?.localName === "input" || target?.localName === "textarea" || target?.isContentEditable === true;
  if (!isTextField) {
    return false;
  }
  if (!event.metaKey && !event.ctrlKey && !event.altKey) {
    return true;
  }
  return (event.metaKey || event.ctrlKey) && EDITING_KEYS.has(event.key.toLowerCase());
}
var Session = class {
  /** Records for nodes that exist; removed nodes are forgotten. */
  nodes = /* @__PURE__ */ new Map();
  /** Every id ever created, since ids are never reused. `0` means "none" and is never valid. */
  usedIDs = /* @__PURE__ */ new Set([0, ROOT_NODE]);
  strings = [];
  document;
  send;
  registry;
  /** The element last clicked, a dialog's opener when nothing has the focus. */
  lastClicked = null;
  /** Where each open dialog returns the focus when it closes. */
  openers = /* @__PURE__ */ new WeakMap();
  /** The plugins whose renderers have started loading. */
  startedPlugins = /* @__PURE__ */ new Set();
  /** Calls on plugin elements waiting for their element to be defined, chained in order. */
  pendingCalls = /* @__PURE__ */ new WeakMap();
  /** The layout overlay, while the root's `data-spar-overlay` asks for it. */
  overlay = null;
  /** Watches the elements Swift listens to for `resize`, created when the first one is. */
  resizeObserver = null;
  /** The handler for each watched element. */
  resizeHandlers = /* @__PURE__ */ new Map();
  /** Set for an extension instance's session. */
  embedding;
  /** Records the last click, for `showModal`. */
  clickListener;
  /** Hears about extension slots, in an app's session. */
  slots;
  /** Each element that has been a slot, by node id, and those a frame changed. */
  slotNodes = /* @__PURE__ */ new Map();
  changedSlots = /* @__PURE__ */ new Set();
  /** The attributes and styles frames set on the root, removed when the session closes. */
  rootAttributes = /* @__PURE__ */ new Set();
  rootStyles = /* @__PURE__ */ new Set();
  /** Animated segments, entering and leaving elements. */
  motion;
  /** The menus in this session's root, which the renderer opens and moves through itself. */
  menus;
  /** The `input` reports controls are holding back, sent before any other message. */
  held = new HeldReports();
  /** Whether held reports are being sent, so the messages they build don't flush again. */
  flushing = false;
  /** Coalesces the reports of range inputs and tells Swift where an edit begins and ends. */
  sliders;
  /** Debounces search fields, clears them and tells Swift when Enter submits one. */
  searchFields;
  /** Grows a text editor with its text where the engine does not do it in CSS. */
  textEditors;
  /** Opens the context menus in this session's root, through `menus`. */
  contextMenus;
  /** The arrow keys of the radio groups in this session's root. */
  radioGroups;
  /** The arrow keys of the toolbars in this session's root. */
  toolbars;
  /** The shared tooltip that shows `.help`. */
  tooltips;
  /** Drags between the draggable views and drop destinations in this session's root. */
  drags;
  /** What Swift has heard of hover, and the events a drag held back. */
  hovers = new HoverReports();
  /** Opens, places and dismisses the popovers in this session's root. */
  popovers;
  /** The keyboard, focus and clicks of the selectable lists in this session's root. */
  lists;
  /** Titles the texts a line limit cut with their full text. */
  clippedText;
  /** Shows the first child of each ViewThatFits that fits the space it is offered. */
  fits;
  taps;
  scrollPositions;
  textLinks;
  pdfs;
  /** The elements Swift listens on for clicks, which a tap around them leaves alone. */
  clickHeard = /* @__PURE__ */ new WeakSet();
  /** The files the app opens and saves through the page, made when it first asks. */
  files;
  fileOptions;
  /** The URLs the app opens through the page, made when it first asks. */
  urls;
  urlOptions;
  constructor(root, send, registry, embedding, slots, files, urls) {
    this.document = root.ownerDocument;
    this.fileOptions = files;
    this.urlOptions = urls;
    this.send = (message) => {
      if (!this.flushing) {
        this.flushing = true;
        try {
          this.held.flushAll(performance.now());
        } finally {
          this.flushing = false;
        }
      }
      send(message);
    };
    this.registry = registry;
    this.embedding = embedding;
    this.slots = embedding === void 0 ? slots : void 0;
    this.nodes.set(ROOT_NODE, record(root, ROOT_KIND));
    this.motion = new Motion({ send: this.send }, root);
    this.menus = new Menus(root, embedding === void 0);
    this.sliders = new Sliders(root, void 0, this.held);
    this.searchFields = new SearchFields(root, this.held);
    this.textEditors = new TextEditors(root);
    this.contextMenus = new ContextMenus(root, this.menus);
    this.radioGroups = new RadioGroups(root);
    this.toolbars = new Toolbars(root);
    this.tooltips = new Tooltips(root);
    this.drags = new Drags(root);
    this.drags.onEnd = (isOver) => this.hovers.reconcile(isOver);
    this.popovers = new Popovers(root);
    this.lists = new Lists(root);
    this.clippedText = new ClippedText(this.document);
    this.fits = new ViewsThatFit(root);
    this.taps = new Taps(root, (element) => this.clickHeard.has(element));
    this.scrollPositions = new ScrollPositions(root);
    this.textLinks = new TextLinks(root);
    this.pdfs = new PDFViewers(root);
    this.clickListener = (event) => {
      const target = event.target;
      this.lastClicked = target?.closest?.(FOCUSABLE3) ?? target;
    };
    this.document.addEventListener("click", this.clickListener, true);
  }
  /** Whether this session renders an extension instance rather than an app. */
  get isEmbedded() {
    return this.embedding !== void 0;
  }
  /** Answers the URL requests the desktop app hasn't answered as not opened. */
  closeURLs() {
    this.urls?.close();
  }
  /**
   * Ends the session: removes everything it rendered and every listener it added, so nothing
   * of it is left on the page.
   */
  close() {
    const root = this.nodes.get(ROOT_NODE);
    if (root === void 0) {
      return;
    }
    for (const child of root.children) {
      this.nodes.get(child)?.dom.remove();
    }
    this.forget(ROOT_NODE);
    const element = root.dom;
    for (const name of this.rootAttributes) {
      element.removeAttribute(name);
    }
    for (const name of this.rootStyles) {
      element.style.removeProperty(name);
    }
    if (this.rootStyles.size > 0 && element.getAttribute("style") === "") {
      element.removeAttribute("style");
    }
    this.document.removeEventListener("click", this.clickListener, true);
    this.closeURLs();
    this.motion.close();
    this.menus.close();
    this.sliders.close();
    this.searchFields.close();
    this.textEditors.close();
    this.contextMenus.close();
    this.radioGroups.close();
    this.toolbars.close();
    this.tooltips.close();
    this.drags.onEnd = null;
    this.drags.close();
    this.popovers.close();
    this.lists.close();
    this.clippedText.close();
    this.fits.close();
    this.taps.close();
    this.scrollPositions.close();
    this.textLinks.close();
    this.pdfs.close();
    this.resizeObserver?.disconnect();
    this.resizeObserver = null;
    this.overlay?.remove();
    this.overlay = null;
  }
  /**
   * Validates a whole frame without changing anything.
   *
   * @returns the strings the frame defines, to pass to `commit`.
   * @throws {ProtocolError} for the first op that cannot be applied.
   */
  validate(ops, offsets) {
    const stage = new Stage(this);
    ops.forEach((op, index) => stage.check(op, offsets[index] ?? 0));
    return stage.newStrings;
  }
  /**
   * Applies a validated frame.
   *
   * @returns errors from DOM property assignments that threw. Those assignments are skipped;
   *   the rest of the frame is applied.
   */
  commit(ops, offsets, newStrings) {
    this.strings.push(...newStrings);
    const failures = [];
    ops.forEach((op, index) => {
      const failure = this.applyOp(op, offsets[index] ?? 0);
      if (failure) {
        failures.push(failure);
      }
    });
    this.motion.finishFrame();
    this.reportSlots();
    return failures;
  }
  /** Tells the slot observer how each slot the frame changed stands now. */
  reportSlots() {
    if (this.changedSlots.size === 0) {
      return;
    }
    const states = [];
    for (const element of this.changedSlots) {
      const id = this.slotNodes.get(element);
      const exists = id !== void 0 && this.nodes.get(id)?.dom === element;
      const name = exists ? element.getAttribute("data-spar-extension") : null;
      states.push({ element, name, input: name === null ? null : element.getAttribute("data-spar-input") });
      if (name === null) {
        this.slotNodes.delete(element);
      }
    }
    this.changedSlots.clear();
    this.slots?.update(states);
  }
  string(sid) {
    return this.strings[sid - 1] ?? "";
  }
  node(id) {
    const node = this.nodes.get(id);
    if (!node) {
      throw new Error(`renderer invariant broken: node ${id} missing after validation`);
    }
    return node;
  }
  element(id) {
    return this.node(id).dom;
  }
  /**
   * Loads a plugin's renderer unless its element is already defined, starting each plugin's
   * load once; reports a failure once.
   */
  loadPlugin(namespace, tag) {
    const registry = this.document.defaultView?.customElements;
    if (registry?.get(tag) !== void 0 || this.startedPlugins.has(namespace)) {
      return;
    }
    this.startedPlugins.add(namespace);
    this.registry.load(namespace).catch((error) => {
      const reason = error instanceof Error ? error.message : String(error);
      this.send(JSON.stringify({
        t: "error",
        code: "pluginLoadFailed",
        offset: 0,
        detail: `the renderer for plugin ${JSON.stringify(namespace)} didn't load: ${reason}`
      }));
    });
  }
  /**
   * Calls a method a plugin element defines. Before the element is defined, the call waits,
   * behind any earlier ones for the same element, so calls always run in order.
   */
  callPluginElement(element, method, args) {
    const registry = this.document.defaultView?.customElements;
    const call = () => {
      const target = element[method];
      if (typeof target === "function") {
        target.apply(element, args);
      }
    };
    const earlier = this.pendingCalls.get(element);
    const defined = registry?.get(element.localName) !== void 0;
    if (defined && earlier === void 0) {
      call();
      return;
    }
    const ready = earlier ?? registry?.whenDefined(element.localName).then(() => void 0) ?? Promise.resolve();
    const next = ready.then(call);
    this.pendingCalls.set(element, next);
    void next.finally(() => {
      if (this.pendingCalls.get(element) === next) {
        this.pendingCalls.delete(element);
      }
    });
  }
  watchSize(element, handler) {
    if (this.resizeObserver === null) {
      const Observer = this.document.defaultView?.ResizeObserver;
      if (Observer === void 0) {
        return;
      }
      this.resizeObserver = new Observer((entries) => this.reportSizes(entries));
    }
    this.resizeHandlers.set(element, handler);
    this.resizeObserver.observe(element);
  }
  unwatchSize(element) {
    this.resizeHandlers.delete(element);
    this.resizeObserver?.unobserve(element);
  }
  /**
   * Sends the sizes that changed in one rendering frame as one message. An element that isn't
   * rendered, such as one on a hidden screen, isn't reported, so it keeps its last size.
   */
  reportSizes(entries) {
    const sizes = [];
    for (const entry of entries) {
      const handler = this.resizeHandlers.get(entry.target);
      if (handler === void 0 || entry.target.getClientRects().length === 0) {
        continue;
      }
      sizes.push({ h: handler, width: entry.contentRect.width, height: entry.contentRect.height });
    }
    if (sizes.length > 0) {
      this.send(JSON.stringify({ t: "sizes", sizes }));
    }
  }
  applyOp(op, offset) {
    switch (op.op) {
      case "defineString":
        return;
      case "create": {
        const kind = this.string(op.kind);
        const plugin = PLUGIN_KIND.exec(kind);
        if (plugin !== null) {
          const element = this.document.createElement(pluginTag(kind));
          this.nodes.set(op.node, record(element, kind));
          this.usedIDs.add(op.node);
          this.motion.noteCreated(element);
          this.loadPlugin(plugin[1] ?? "", pluginTag(kind));
          return;
        }
        const dom = kind === "svg" ? this.document.createElementNS(SVG_NAMESPACE, "svg") : kind.startsWith("svg:") ? this.document.createElementNS(SVG_NAMESPACE, kind.slice(4)) : this.document.createElement(kind);
        this.nodes.set(op.node, record(dom, kind));
        this.usedIDs.add(op.node);
        this.motion.noteCreated(dom);
        return;
      }
      case "createText":
        this.nodes.set(op.node, record(this.document.createTextNode(this.string(op.text)), TEXT_KIND));
        this.usedIDs.add(op.node);
        return;
      case "setText":
        this.node(op.node).dom.data = this.string(op.text);
        return;
      case "setProp": {
        const key = this.string(op.key);
        const element = this.element(op.node);
        if (this.slots !== void 0 && (key === "data-spar-extension" || key === "data-spar-input")) {
          this.slotNodes.set(element, op.node);
          this.changedSlots.add(element);
        }
        return this.setProp(element, key, this.jsValue(op.value), offset);
      }
      case "setStyle": {
        const style = this.element(op.node).style;
        const key = this.string(op.key);
        if (op.node === ROOT_NODE) {
          this.rootStyles.add(key);
        }
        const value = this.jsValue(op.value);
        if (value === null) {
          style.removeProperty(key);
        } else {
          style.setProperty(key, String(value));
        }
        return;
      }
      case "setClass":
        if (op.node === ROOT_NODE) {
          this.rootAttributes.add("class");
        }
        this.element(op.node).setAttribute("class", this.string(op.classes));
        return;
      case "insert": {
        const parent = this.node(op.parent);
        const child = this.node(op.child);
        const before = op.before === 0 ? null : this.node(op.before).dom;
        parent.dom.insertBefore(child.dom, before);
        this.nodes.get(child.parent)?.children.delete(op.child);
        parent.children.add(op.child);
        child.parent = op.parent;
        if (child.kind !== TEXT_KIND) {
          this.motion.inserted(child.dom, parent.dom);
        }
        return;
      }
      case "remove": {
        const node = this.node(op.node);
        node.dom.remove();
        this.nodes.get(node.parent)?.children.delete(op.node);
        this.forget(op.node);
        return;
      }
      case "listen": {
        const node = this.node(op.node);
        const kind = this.string(op.event);
        const existing = node.listeners.get(kind);
        if (existing) {
          existing.target.removeEventListener(kind, existing.listener);
        }
        const handler = op.handler;
        const element = node.dom;
        if (kind === "resize") {
          this.watchSize(element, handler);
          const target = { removeEventListener: () => this.unwatchSize(element) };
          node.listeners.set(kind, { handler, listener: () => {
          }, target });
          return;
        }
        if (kind === "cancel" && node.kind === "dialog") {
          const listener2 = (event) => {
            if (event.type === "keydown") {
              const keyboard = event;
              if (keyboard.key !== "Escape" || keyboard.isComposing || keyboard.defaultPrevented) {
                return;
              }
              keyboard.stopPropagation();
            }
            event.preventDefault();
            this.send(eventMessage(handler, kind, event, element, node));
          };
          element.addEventListener("keydown", listener2);
          element.addEventListener("cancel", listener2);
          const target = {
            removeEventListener: () => {
              element.removeEventListener("keydown", listener2);
              element.removeEventListener("cancel", listener2);
            }
          };
          node.listeners.set(kind, { handler, listener: listener2, target });
          return;
        }
        if (HOVER_EVENTS.has(kind)) {
          const send = () => this.send(JSON.stringify({ t: "event", h: handler, kind }));
          this.hovers.listen(element, kind, send);
          const listener2 = (event) => {
            if (!hoverIsHeard(event, false)) {
              return;
            }
            if (this.drags.isDragging) {
              this.hovers.hold(element);
              return;
            }
            if (this.hovers.report(element, kind)) {
              send();
            }
          };
          node.dom.addEventListener(kind, listener2);
          node.listeners.set(kind, { handler, listener: listener2, target: node.dom });
          return;
        }
        if (kind === "spar-submit" && element.localName === "input") {
          const listener2 = (event) => {
            const keyboard = event;
            if (this.searchFields.isSearch(element) || keyboard.key !== "Enter" || keyboard.isComposing || keyboard.keyCode === 229 || keyboard.defaultPrevented || keyboard.shiftKey || keyboard.ctrlKey || keyboard.altKey || keyboard.metaKey) {
              return;
            }
            keyboard.preventDefault();
            this.send(eventMessage(handler, kind, new Event(kind), element, node));
          };
          const submitted = (event) => {
            if (this.searchFields.isSearch(element)) {
              this.send(eventMessage(handler, kind, event, element, node));
            }
          };
          element.addEventListener("keydown", listener2);
          element.addEventListener("spar-submit", submitted);
          const target = {
            removeEventListener: () => {
              element.removeEventListener("keydown", listener2);
              element.removeEventListener("spar-submit", submitted);
            }
          };
          node.listeners.set(kind, { handler, listener: listener2, target });
          return;
        }
        if (op.node === ROOT_NODE && kind === "popstate" && !this.isEmbedded) {
          const target = this.document.defaultView;
          if (target === null) {
            return;
          }
          const listener2 = (event) => this.send(eventMessage(handler, kind, event, element, node));
          target.addEventListener(kind, listener2);
          node.listeners.set(kind, { handler, listener: listener2, target });
          return;
        }
        if (op.node === ROOT_NODE && (kind === "keydown" || kind === "keyup")) {
          const target = this.isEmbedded ? element : this.document;
          const listener2 = (event) => {
            const keyboard = event;
            if (!isListedShortcut(element, keyboard) || fieldKeepsKey(keyboard)) {
              return;
            }
            keyboard.preventDefault();
            this.send(eventMessage(handler, kind, event, element, node));
          };
          target.addEventListener(kind, listener2);
          node.listeners.set(kind, { handler, listener: listener2, target });
          return;
        }
        const listener = (event) => {
          const message = () => this.send(eventMessage(handler, kind, event, element, node));
          if (kind === "input" && this.sliders.isRange(element)) {
            this.sliders.report(element, message);
          } else if (kind === "input" && this.searchFields.isSearch(element) && this.searchFields.debounce(element) > 0) {
            this.searchFields.report(element, message);
          } else {
            message();
          }
        };
        node.dom.addEventListener(kind, listener);
        node.listeners.set(kind, { handler, listener, target: node.dom });
        if (kind === "click") {
          this.clickHeard.add(element);
        }
        return;
      }
      case "unlisten": {
        const node = this.node(op.node);
        const kind = this.string(op.event);
        const existing = node.listeners.get(kind);
        if (existing) {
          existing.target.removeEventListener(kind, existing.listener);
          node.listeners.delete(kind);
        }
        if (kind === "click") {
          this.clickHeard.delete(node.dom);
        }
        if (HOVER_EVENTS.has(kind)) {
          this.hovers.unlisten(node.dom, kind);
        }
        return;
      }
      case "call": {
        const element = this.element(op.node);
        const args = op.args.map((arg) => this.jsValue(arg));
        if (this.nodes.get(op.node)?.kind.includes("/")) {
          this.callPluginElement(element, this.string(op.method), args);
          return;
        }
        if (FILE_METHODS.has(this.string(op.method))) {
          this.files ??= new PageFiles(element, this.fileOptions);
          this.files.call(this.string(op.method), args);
          return;
        }
        if (this.string(op.method) === PDF_METHOD) {
          this.pdfs.load(element, args[0], args[1], args[2]);
          return;
        }
        if (this.string(op.method) === OPEN_URL_METHOD) {
          this.urls ??= new PageURLs(element, this.urlOptions);
          this.urls.call(args[0], args[1]);
          return;
        }
        switch (this.string(op.method)) {
          case "focus":
            element.focus();
            return;
          case "blur":
            element.blur();
            return;
          case "scrollIntoView":
            {
              const moved = scrollWithinNearest(
                element,
                args[0] ?? "nearest"
              );
              if (moved !== null) {
                this.scrollPositions.requested(moved);
              }
            }
            return;
          case "select":
            element.select();
            return;
          case "showModal": {
            const dialog = element;
            if (dialog.open) {
              return;
            }
            const active = this.document.activeElement;
            const opener = active !== null && active !== this.document.body ? active : this.lastClicked;
            if (opener !== null) {
              this.openers.set(dialog, opener);
            }
            dialog.showModal();
            return;
          }
          case "close": {
            const dialog = element;
            dialog.close();
            const opener = this.openers.get(dialog);
            this.openers.delete(dialog);
            const active = this.document.activeElement;
            const lost = active === null || active === this.document.body || dialog.contains(active);
            if (opener !== void 0 && opener.isConnected !== false && lost) {
              opener.focus();
            }
            return;
          }
          case "showPopover": {
            const active = this.document.activeElement;
            const opener = active !== null && active !== this.document.body ? active : this.lastClicked;
            this.popovers.show(element, opener);
            return;
          }
          case "hidePopover":
            this.popovers.hide(element);
            return;
          case EMIT_METHOD:
            this.embedding?.emit(args[0]);
            return;
          case "pushHistory":
          case "replaceHistory": {
            const [url, index] = args;
            const history = this.document.defaultView?.history;
            if (this.string(op.method) === "pushHistory") {
              history?.pushState({ spar: index }, "", url);
            } else {
              history?.replaceState({ spar: index }, "", url);
            }
            return;
          }
        }
        return;
      }
      case "setInputValue": {
        const node = this.node(op.node);
        const input = node.dom;
        const value = this.string(op.value);
        if (this.held.holds(input)) {
          return;
        }
        if (op.seq >= node.reportedSeq && input.value !== value) {
          input.value = value;
        }
        this.sliders.sync(input);
        this.textEditors.sync(input);
        return;
      }
      case "animate": {
        const scope = op.scope === 0 ? null : this.element(op.scope);
        this.motion.segment(scope, () => this.elementsIn(op.scope), {
          duration: this.number(op.duration),
          bounce: this.number(op.bounce)
        });
        return;
      }
      case "leave":
        this.motion.leave(this.element(op.node), op.node);
        return;
      case "refuseDrops":
        this.drags.refuse(
          op.refusals.map(({ node, reason }) => ({
            element: this.element(node),
            reason: reason === 0 ? null : this.string(reason)
          }))
        );
        return;
    }
  }
  /** The Swift-made elements in a node's subtree, the node first, each with its parent. */
  elementsIn(id) {
    const found = [];
    const visit = (node, parent) => {
      const record2 = this.nodes.get(node);
      if (!record2 || record2.kind === TEXT_KIND) {
        return;
      }
      const element = record2.dom;
      found.push({ element, parent });
      for (const child of record2.children) {
        visit(child, element);
      }
    };
    visit(id, null);
    return found;
  }
  number(value) {
    return value.type === "int" || value.type === "float" ? value.value : null;
  }
  setProp(element, key, value, offset) {
    if (key.startsWith(".")) {
      const name = key.slice(1);
      try {
        element[name] = value;
      } catch (error) {
        const reason = error instanceof Error ? error.message : String(error);
        return new ProtocolError("invalidValue", offset, `assigning property ${name} failed (${reason})`);
      }
      if (SLIDER_PROPS.has(key)) {
        this.sliders.sync(element);
      }
      return;
    }
    if (element === this.nodes.get(ROOT_NODE)?.dom) {
      this.rootAttributes.add(key);
    }
    if (value === null || value === false) {
      element.removeAttribute(key);
    } else {
      element.setAttribute(key, value === true ? "" : String(value));
    }
    if (SLIDER_PROPS.has(key)) {
      this.sliders.sync(element);
    }
    if (key === PDF_ATTRIBUTE) {
      this.pdfs.page(element);
    }
    if (element !== this.nodes.get(ROOT_NODE)?.dom || this.isEmbedded) {
      return;
    }
    if (key === "data-spar-title" && typeof value === "string") {
      this.document.title = value;
    }
    if (key === "data-spar-overlay") {
      if (value === "layout" && this.overlay === null) {
        this.overlay = new LayoutOverlay(element);
      } else if (value !== "layout" && this.overlay !== null) {
        this.overlay.remove();
        this.overlay = null;
      }
    }
    return;
  }
  jsValue(value) {
    switch (value.type) {
      case "null":
        return null;
      case "bool":
      case "int":
      case "float":
        return value.value;
      case "string":
        return this.string(value.sid);
      case "bytes":
        return value.bytes;
    }
  }
  forget(id) {
    const node = this.nodes.get(id);
    if (!node) {
      return;
    }
    this.nodes.delete(id);
    if (node.kind !== TEXT_KIND) {
      this.motion.forget(node.dom);
      this.pdfs.forget(node.dom);
    }
    if (this.slotNodes.has(node.dom)) {
      this.changedSlots.add(node.dom);
    }
    for (const [kind, listener] of node.listeners) {
      listener.target.removeEventListener(kind, listener.listener);
    }
    for (const child of node.children) {
      this.forget(child);
    }
  }
  /** Whether every element has a member of this name, as `remove` and `focus` are. */
  isBuiltInElementMember(name) {
    const prototype = this.document.defaultView?.HTMLElement?.prototype;
    return prototype !== void 0 && name in prototype;
  }
  /** Whether a namespaced kind has a plugin renderer. */
  hasPlugin(namespace) {
    return this.registry.has(namespace);
  }
};
function record(dom, kind) {
  return { dom, kind, parent: 0, children: /* @__PURE__ */ new Set(), listeners: /* @__PURE__ */ new Map(), reportedSeq: 0 };
}
var Stage = class {
  newStrings = [];
  session;
  created = /* @__PURE__ */ new Map();
  parents = /* @__PURE__ */ new Map();
  removed = /* @__PURE__ */ new Set();
  /** Whether each node the frame has set `popover` on has it afterwards. */
  popoverSet = /* @__PURE__ */ new Map();
  /** Which nodes have the PDF viewer attribute, as the frame leaves them. */
  pdfSet = /* @__PURE__ */ new Map();
  constructor(session) {
    this.session = session;
  }
  check(op, offset) {
    switch (op.op) {
      case "defineString": {
        const next = this.session.strings.length + this.newStrings.length + 1;
        if (op.sid !== next) {
          throw new ProtocolError("stringOutOfOrder", offset, `string ${op.sid} defined, expected ${next}`);
        }
        this.newStrings.push(op.value);
        return;
      }
      case "create": {
        this.checkNewNode(op.node, offset);
        const kind = this.string(op.kind, offset);
        this.checkKind(kind, offset);
        this.created.set(op.node, { kind });
        this.parents.set(op.node, 0);
        return;
      }
      case "createText":
        this.checkNewNode(op.node, offset);
        this.string(op.text, offset);
        this.created.set(op.node, { kind: TEXT_KIND });
        this.parents.set(op.node, 0);
        return;
      case "setText":
        if (this.node(op.node, offset).kind !== TEXT_KIND) {
          throw new ProtocolError("wrongNodeType", offset, `setText on element ${op.node}`);
        }
        this.string(op.text, offset);
        return;
      case "setProp":
        this.element(op.node, offset);
        if (op.value.type === "bytes") {
          throw new ProtocolError("invalidValue", offset, "a property value cannot be bytes");
        }
        this.checkProp(this.string(op.key, offset), this.value(op.value, offset), offset);
        if (this.string(op.key, offset) === "popover") {
          const value = this.value(op.value, offset);
          this.popoverSet.set(op.node, value !== null && value !== false);
        }
        if (this.string(op.key, offset) === PDF_ATTRIBUTE) {
          const value = this.value(op.value, offset);
          this.pdfSet.set(op.node, value !== null && value !== false);
        }
        return;
      case "setStyle": {
        this.element(op.node, offset);
        this.string(op.key, offset);
        if (op.value.type === "bool" || op.value.type === "bytes") {
          throw new ProtocolError("invalidValue", offset, `a style value cannot be a ${op.value.type}`);
        }
        this.value(op.value, offset);
        return;
      }
      case "setClass":
        this.element(op.node, offset);
        this.string(op.classes, offset);
        return;
      case "insert":
        this.checkInsert(op.parent, op.child, op.before, offset);
        this.parents.set(op.child, op.parent);
        return;
      case "remove":
        this.node(op.node, offset);
        if (op.node === ROOT_NODE) {
          throw new ProtocolError("invalidInsert", offset, "the root cannot be removed");
        }
        this.removed.add(op.node);
        return;
      case "listen":
        this.element(op.node, offset);
        if (this.string(op.event, offset) === "") {
          throw new ProtocolError("invalidValue", offset, "empty event name");
        }
        return;
      case "unlisten":
        this.element(op.node, offset);
        this.string(op.event, offset);
        return;
      case "call": {
        const node = this.element(op.node, offset);
        const method = this.string(op.method, offset);
        if (node.kind.includes("/")) {
          const builtIn = this.session.isBuiltInElementMember(method);
          if (!PROPERTY_NAME.test(method) || builtIn) {
            throw new ProtocolError("unknownMethod", offset, `${JSON.stringify(method)} isn't a plugin element's method`);
          }
          op.args.forEach((arg) => this.value(arg, offset));
          return;
        }
        if (method === EMIT_METHOD) {
          if (!this.session.isEmbedded) {
            throw new ProtocolError("unknownMethod", offset, `${method} is only for an extension instance's root`);
          }
          if (op.node !== ROOT_NODE) {
            throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}`);
          }
          const [event] = op.args;
          if (op.args.length !== 1 || event?.type !== "string" || !isJSON(this.string(event.sid, offset))) {
            throw new ProtocolError("invalidValue", offset, `${method} takes the event's JSON text`);
          }
          return;
        }
        if (FILE_METHODS.has(method)) {
          if (op.node !== ROOT_NODE) {
            throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}`);
          }
          if (this.session.isEmbedded) {
            throw new ProtocolError("unknownMethod", offset, `${method} isn't available to an extension instance`);
          }
          const types = FILE_CALLS[method] ?? [];
          if (op.args.length !== types.length || op.args.some((arg, index) => arg.type !== types[index])) {
            throw new ProtocolError("invalidValue", offset, `${method} takes ${types.join(", ")}`);
          }
          op.args.forEach((arg) => this.value(arg, offset));
          return;
        }
        if (method === PDF_METHOD) {
          if (!this.hasPDF(op.node)) {
            throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}, which has no ${PDF_ATTRIBUTE} attribute`);
          }
          const [at, total, bytes] = op.args;
          if (op.args.length !== 3 || at?.type !== "int" || total?.type !== "int" || bytes?.type !== "bytes") {
            throw new ProtocolError("invalidValue", offset, `${method} takes an offset, a total and bytes`);
          }
          const clears = total.value === 0 && at.value === 0 && bytes.bytes.length === 0;
          if (!clears && (at.value < 0 || bytes.bytes.length === 0 || at.value + bytes.bytes.length > total.value)) {
            throw new ProtocolError("invalidValue", offset, `${method} takes a chunk that lies within the document`);
          }
          return;
        }
        if (method === OPEN_URL_METHOD) {
          if (op.node !== ROOT_NODE) {
            throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}`);
          }
          if (this.session.isEmbedded) {
            throw new ProtocolError("unknownMethod", offset, `${method} isn't available to an extension instance`);
          }
          const [id, url] = op.args;
          if (op.args.length !== 2 || id?.type !== "int" || url?.type !== "string") {
            throw new ProtocolError("invalidValue", offset, `${method} takes an id and a URL`);
          }
          op.args.forEach((arg) => this.value(arg, offset));
          return;
        }
        if (!METHODS.has(method)) {
          throw new ProtocolError("unknownMethod", offset, `unknown method ${JSON.stringify(method)}`);
        }
        if (method === "scrollIntoView") {
          const [alignment] = op.args;
          if (op.args.length > 1 || alignment !== void 0 && (alignment.type !== "string" || !SCROLL_ALIGNMENTS.has(this.string(alignment.sid, offset)))) {
            throw new ProtocolError("invalidValue", offset, `${method} takes start, center, end or nearest`);
          }
        }
        if (method === "select" && !TEXT_INPUT_KINDS.has(node.kind)) {
          throw new ProtocolError("wrongNodeType", offset, `select on ${node.kind}`);
        }
        if (DIALOG_METHODS.has(method) && node.kind !== "dialog") {
          throw new ProtocolError("wrongNodeType", offset, `${method} on ${node.kind}`);
        }
        if (POPOVER_METHODS.has(method) && !this.hasPopover(op.node)) {
          throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}, which has no popover attribute`);
        }
        if (ROOT_METHODS.has(method) !== (op.node === ROOT_NODE)) {
          throw new ProtocolError("wrongNodeType", offset, `${method} on node ${op.node}`);
        }
        if (ROOT_METHODS.has(method) && this.session.isEmbedded) {
          throw new ProtocolError("unknownMethod", offset, `${method} isn't available to an extension instance`);
        }
        if (ROOT_METHODS.has(method)) {
          const [url, index] = op.args;
          if (op.args.length !== 2 || url?.type !== "string" || index?.type !== "int") {
            throw new ProtocolError("invalidValue", offset, `${method} takes a URL and an index`);
          }
        }
        op.args.forEach((arg) => this.value(arg, offset));
        return;
      }
      case "setInputValue":
        if (!TEXT_INPUT_KINDS.has(this.element(op.node, offset).kind)) {
          throw new ProtocolError("wrongNodeType", offset, `setInputValue on node ${op.node}`);
        }
        this.string(op.value, offset);
        return;
      case "animate": {
        if (op.scope !== 0) {
          this.element(op.scope, offset);
        }
        const duration = this.value(op.duration, offset);
        const bounce = this.value(op.bounce, offset);
        const valid = duration === null && bounce === null || typeof duration === "number" && Number.isFinite(duration) && duration >= 0 && typeof bounce === "number" && Number.isFinite(bounce);
        if (!valid) {
          throw new ProtocolError("invalidValue", offset, "animate takes a duration of at least 0 and a bounce, or neither");
        }
        return;
      }
      case "leave":
        this.element(op.node, offset);
        if (op.node === ROOT_NODE) {
          throw new ProtocolError("invalidInsert", offset, "the root cannot leave");
        }
        return;
      case "refuseDrops":
        for (const { node, reason } of op.refusals) {
          this.element(node, offset);
          if (reason !== 0) {
            this.string(reason, offset);
          }
        }
        return;
    }
  }
  string(sid, offset) {
    const existing = this.session.strings.length;
    const value = sid >= 1 && sid <= existing ? this.session.strings[sid - 1] : this.newStrings[sid - existing - 1];
    if (value === void 0) {
      throw new ProtocolError("unknownString", offset, `string ${sid} is not defined`);
    }
    return value;
  }
  value(value, offset) {
    switch (value.type) {
      case "null":
        return null;
      case "bool":
      case "int":
      case "float":
        return value.value;
      case "string":
        return this.string(value.sid, offset);
      case "bytes":
        return value.bytes;
    }
  }
  parentOf(id) {
    return this.parents.get(id) ?? this.session.nodes.get(id)?.parent ?? 0;
  }
  /** The node as staged, if it exists and no ancestor of it has been removed. */
  node(id, offset) {
    const shape = this.created.get(id) ?? this.session.nodes.get(id);
    let exists = shape !== void 0;
    for (let current = id; exists && current !== 0; current = this.parentOf(current)) {
      exists = !this.removed.has(current);
    }
    if (!shape || !exists) {
      throw new ProtocolError("unknownNode", offset, `node ${id} does not exist`);
    }
    return shape;
  }
  /** Whether a node has the `popover` attribute as the frame leaves it. */
  hasPopover(id) {
    const staged = this.popoverSet.get(id);
    if (staged !== void 0) {
      return staged;
    }
    const dom = this.session.nodes.get(id)?.dom;
    return dom?.getAttribute("popover") != null;
  }
  /** Whether a node has the PDF viewer attribute as the frame leaves it. */
  hasPDF(id) {
    const staged = this.pdfSet.get(id);
    if (staged !== void 0) {
      return staged;
    }
    const dom = this.session.nodes.get(id)?.dom;
    return dom?.getAttribute(PDF_ATTRIBUTE) != null;
  }
  element(id, offset) {
    const shape = this.node(id, offset);
    if (shape.kind === TEXT_KIND) {
      throw new ProtocolError("wrongNodeType", offset, `node ${id} is a text node`);
    }
    return shape;
  }
  checkNewNode(id, offset) {
    if (this.session.usedIDs.has(id) || this.created.has(id)) {
      throw new ProtocolError("duplicateNode", offset, `node id ${id} was used before`);
    }
  }
  checkKind(kind, offset) {
    const slash = kind.indexOf("/");
    if (slash >= 0) {
      if (!PLUGIN_KIND.test(kind)) {
        throw new ProtocolError("forbiddenKind", offset, `plugin kind ${JSON.stringify(kind)} isn't namespace/name`);
      }
      if (!this.session.hasPlugin(kind.slice(0, slash))) {
        throw new ProtocolError("unknownPlugin", offset, `no plugin renders ${JSON.stringify(kind)}`);
      }
      return;
    }
    const valid = kind === "svg" || HTML_KIND.test(kind) || SVG_KIND.test(kind);
    const name = kind.startsWith("svg:") ? kind.slice(4) : kind;
    if (!valid || FORBIDDEN_KINDS.has(name)) {
      throw new ProtocolError("forbiddenKind", offset, `kind ${JSON.stringify(kind)} is not allowed`);
    }
  }
  checkProp(key, value, offset) {
    const isProperty = key.startsWith(".");
    const name = isProperty ? key.slice(1) : key;
    if (!(isProperty ? PROPERTY_NAME : ATTRIBUTE_NAME).test(name)) {
      throw new ProtocolError("invalidValue", offset, `invalid ${isProperty ? "property" : "attribute"} name ${JSON.stringify(name)}`);
    }
    const lower = name.toLowerCase();
    const forbidden = lower.startsWith("on") || FORBIDDEN_PROPERTIES.has(lower) || URL_NAMES.has(lower) && typeof value === "string" && isScriptURL(value);
    if (forbidden) {
      throw new ProtocolError("forbiddenProp", offset, `${JSON.stringify(key)} is not allowed`);
    }
  }
  checkInsert(parentID, childID, beforeID, offset) {
    if (this.node(parentID, offset).kind === TEXT_KIND) {
      throw new ProtocolError("wrongNodeType", offset, `cannot insert into text node ${parentID}`);
    }
    this.node(childID, offset);
    if (childID === ROOT_NODE) {
      throw new ProtocolError("invalidInsert", offset, "the root cannot be inserted");
    }
    if (beforeID !== 0) {
      this.node(beforeID, offset);
      if (beforeID === childID || this.parentOf(beforeID) !== parentID) {
        throw new ProtocolError("invalidInsert", offset, `node ${beforeID} is not another child of ${parentID}`);
      }
    }
    for (let current = parentID; current !== 0; current = this.parentOf(current)) {
      if (current === childID) {
        throw new ProtocolError("invalidInsert", offset, `inserting ${childID} into ${parentID} makes a cycle`);
      }
    }
  }
};
function isJSON(text) {
  try {
    JSON.parse(text);
    return true;
  } catch {
    return false;
  }
}
function isScriptURL(url) {
  return url.replace(/[\x00-\x20]/g, "").toLowerCase().startsWith("javascript:");
}

// src/decode.ts
var utf8 = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
function decodeFrame(bytes) {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (bytes.length < FrameHeader.byteCount) {
    throw new ProtocolError("truncated", bytes.length);
  }
  if (view.getUint8(0) !== FrameHeader.magic[0] || view.getUint8(1) !== FrameHeader.magic[1]) {
    throw new ProtocolError("badMagic", 0);
  }
  const version = view.getUint8(2);
  if (version < FrameHeader.oldestVersion || version > FrameHeader.protocolVersion) {
    throw new ProtocolError("unsupportedVersion", 2, `unsupported version ${view.getUint8(2)}`);
  }
  if (view.getUint8(3) !== FrameHeader.patchBatchKind) {
    throw new ProtocolError("unknownFrameKind", 3, `unknown frame kind ${hexByte(view.getUint8(3))}`);
  }
  const end = FrameHeader.byteCount + view.getUint32(4, true);
  if (bytes.length < end) {
    throw new ProtocolError("truncated", bytes.length);
  }
  if (bytes.length > end) {
    throw new ProtocolError("lengthMismatch", end);
  }
  const reader = new Reader(bytes, view, FrameHeader.byteCount, end);
  const ops = [];
  const offsets = [];
  while (reader.offset < end) {
    offsets.push(reader.offset);
    ops.push(reader.op());
  }
  return { ops, offsets };
}
var Reader = class {
  offset;
  bytes;
  view;
  end;
  constructor(bytes, view, offset, end) {
    this.bytes = bytes;
    this.view = view;
    this.offset = offset;
    this.end = end;
  }
  op() {
    const start2 = this.offset;
    const code = this.byte();
    switch (code) {
      case Opcode.defineString:
        return { op: "defineString", sid: this.varint(), value: this.string() };
      case Opcode.create:
        return { op: "create", node: this.varint(), kind: this.varint() };
      case Opcode.createText:
        return { op: "createText", node: this.varint(), text: this.varint() };
      case Opcode.setText:
        return { op: "setText", node: this.varint(), text: this.varint() };
      case Opcode.setProp:
        return { op: "setProp", node: this.varint(), key: this.varint(), value: this.value() };
      case Opcode.setStyle:
        return { op: "setStyle", node: this.varint(), key: this.varint(), value: this.value() };
      case Opcode.setClass:
        return { op: "setClass", node: this.varint(), classes: this.varint() };
      case Opcode.insert:
        return { op: "insert", parent: this.varint(), child: this.varint(), before: this.varint() };
      case Opcode.remove:
        return { op: "remove", node: this.varint() };
      case Opcode.listen:
        return { op: "listen", node: this.varint(), event: this.varint(), handler: this.varint() };
      case Opcode.unlisten:
        return { op: "unlisten", node: this.varint(), event: this.varint() };
      case Opcode.call: {
        const node = this.varint();
        const method = this.varint();
        const count = this.varint();
        const args = [];
        for (let index = 0; index < count; index++) {
          args.push(this.value());
        }
        return { op: "call", node, method, args };
      }
      case Opcode.setInputValue:
        return { op: "setInputValue", node: this.varint(), value: this.varint(), seq: this.varint() };
      case Opcode.animate:
        return { op: "animate", scope: this.varint(), duration: this.value(), bounce: this.value() };
      case Opcode.leave:
        return { op: "leave", node: this.varint() };
      case Opcode.refuseDrops: {
        const count = this.varint();
        const refusals = [];
        for (let index = 0; index < count; index++) {
          refusals.push({ node: this.varint(), reason: this.varint() });
        }
        return { op: "refuseDrops", refusals };
      }
      default:
        throw new ProtocolError("unknownOp", start2, `unknown op ${hexByte(code)}`);
    }
  }
  value() {
    const start2 = this.offset;
    const tag = this.byte();
    switch (tag) {
      case 0:
        return { type: "null" };
      case 1:
        return { type: "bool", value: false };
      case 2:
        return { type: "bool", value: true };
      case 3:
        return { type: "int", value: this.signedVarint() };
      case 4:
        return this.float64();
      case 5:
        return { type: "string", sid: this.varint() };
      case 6: {
        const length = this.varint();
        if (length > this.end - this.offset) {
          throw new ProtocolError("truncated", this.end);
        }
        const bytes = this.bytes.slice(this.offset, this.offset + length);
        this.offset += length;
        return { type: "bytes", bytes };
      }
      default:
        throw new ProtocolError("unknownValueTag", start2, `unknown value tag ${tag}`);
    }
  }
  byte() {
    if (this.offset >= this.end) {
      throw new ProtocolError("truncated", this.end);
    }
    return this.view.getUint8(this.offset++);
  }
  /** Reads a shortest-form unsigned varint no larger than `2^53 - 1`. */
  varint() {
    const start2 = this.offset;
    let value = 0;
    let scale = 1;
    let count = 0;
    for (; ; ) {
      if (count === 8) {
        throw new ProtocolError("varintOverflow", start2);
      }
      const byte = this.byte();
      count++;
      value += (byte & 127) * scale;
      scale *= 128;
      if ((byte & 128) === 0) {
        if (count > 1 && byte === 0) {
          throw new ProtocolError("overlongVarint", start2);
        }
        break;
      }
    }
    if (value > MAX_UNSIGNED) {
      throw new ProtocolError("varintOverflow", start2);
    }
    return value;
  }
  /**
   * Reads a zigzag varint within `±(2^53 - 1)`.
   *
   * The zigzag form needs up to 54 bits, more than a `Number` holds exactly, so this
   * accumulates `raw >> 1` and the sign bit separately; each fits exactly.
   */
  signedVarint() {
    const start2 = this.offset;
    let half = 0;
    let negative = false;
    let scale = 1;
    let count = 0;
    for (; ; ) {
      if (count === 8) {
        throw new ProtocolError("varintOverflow", start2);
      }
      const byte = this.byte();
      const group = byte & 127;
      if (count === 0) {
        negative = (group & 1) === 1;
        half = group >>> 1;
        scale = 64;
      } else {
        half += group * scale;
        scale *= 128;
      }
      count++;
      if ((byte & 128) === 0) {
        if (count > 1 && byte === 0) {
          throw new ProtocolError("overlongVarint", start2);
        }
        break;
      }
    }
    if (half > MAX_UNSIGNED || half === MAX_UNSIGNED && negative) {
      throw new ProtocolError("varintOverflow", start2);
    }
    return negative ? -half - 1 : half;
  }
  float64() {
    if (this.end - this.offset < 8) {
      throw new ProtocolError("truncated", this.end);
    }
    const low = this.view.getUint32(this.offset, true);
    const high = this.view.getUint32(this.offset + 4, true);
    const value = this.view.getFloat64(this.offset, true);
    this.offset += 8;
    return { type: "float", value, bits: hex32(high) + hex32(low) };
  }
  string() {
    const length = this.varint();
    if (length > this.end - this.offset) {
      throw new ProtocolError("truncated", this.end);
    }
    const start2 = this.offset;
    let slice = this.bytes.subarray(start2, start2 + length);
    if (typeof SharedArrayBuffer !== "undefined" && slice.buffer instanceof SharedArrayBuffer) {
      slice = slice.slice();
    }
    let value;
    try {
      value = utf8.decode(slice);
    } catch {
      throw new ProtocolError("invalidUTF8", start2);
    }
    this.offset += length;
    return value;
  }
};
function hexByte(byte) {
  return "0x" + byte.toString(16).toUpperCase().padStart(2, "0");
}
function hex32(word) {
  return word.toString(16).padStart(8, "0");
}

// src/icon-sprite.ts
var ICON_SYMBOLS = [
  { id: "spar-icon-plus", shapes: [["path", { "d": "M5 12h14" }], ["path", { "d": "M12 5v14" }]] },
  { id: "spar-icon-minus", shapes: [["path", { "d": "M5 12h14" }]] },
  { id: "spar-icon-check", shapes: [["path", { "d": "M20 6 9 17l-5-5" }]] },
  { id: "spar-icon-close", shapes: [["path", { "d": "M18 6 6 18" }], ["path", { "d": "m6 6 12 12" }]] },
  { id: "spar-icon-circle-plus", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["path", { "d": "M8 12h8" }], ["path", { "d": "M12 8v8" }]] },
  { id: "spar-icon-circle-minus", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["path", { "d": "M8 12h8" }]] },
  { id: "spar-icon-circle-check", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["path", { "d": "m16 9-5.5 5.5L8 12" }]] },
  { id: "spar-icon-circle-x", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["path", { "d": "m15 9-6 6" }], ["path", { "d": "m9 9 6 6" }]] },
  { id: "spar-icon-copy", shapes: [["rect", { "width": "14", "height": "14", "x": "8", "y": "8", "rx": "2", "ry": "2" }], ["path", { "d": "M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2" }]] },
  { id: "spar-icon-paste", shapes: [["path", { "d": "M12 14h8" }], ["path", { "d": "M16 4h2a2 2 0 012 2v2.37" }], ["path", { "d": "m17 17 3-3-3-3" }], ["path", { "d": "M8 4H6a2 2 0 00-2 2v14a2 2 0 002 2h12a2 2 0 002-2v-.37" }], ["rect", { "x": "8", "y": "2", "width": "8", "height": "4", "rx": "1" }]] },
  { id: "spar-icon-cut", shapes: [["circle", { "cx": "6", "cy": "6", "r": "3" }], ["path", { "d": "M8.12 8.12 12 12" }], ["path", { "d": "M20 4 8.12 15.88" }], ["circle", { "cx": "6", "cy": "18", "r": "3" }], ["path", { "d": "M14.8 14.8 20 20" }]] },
  { id: "spar-icon-undo", shapes: [["path", { "d": "M9 14 4 9l5-5" }], ["path", { "d": "M4 9h10.5a5.5 5.5 0 0 1 5.5 5.5a5.5 5.5 0 0 1-5.5 5.5H11" }]] },
  { id: "spar-icon-redo", shapes: [["path", { "d": "m15 14 5-5-5-5" }], ["path", { "d": "M20 9H9.5A5.5 5.5 0 0 0 4 14.5A5.5 5.5 0 0 0 9.5 20H13" }]] },
  { id: "spar-icon-refresh", shapes: [["path", { "d": "M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8" }], ["path", { "d": "M21 3v5h-5" }], ["path", { "d": "M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16" }], ["path", { "d": "M8 16H3v5" }]] },
  { id: "spar-icon-save", shapes: [["path", { "d": "M15.2 3a2 2 0 0 1 1.4.6l3.8 3.8a2 2 0 0 1 .6 1.4V19a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z" }], ["path", { "d": "M17 21v-7a1 1 0 0 0-1-1H8a1 1 0 0 0-1 1v7" }], ["path", { "d": "M7 3v4a1 1 0 0 0 1 1h7" }]] },
  { id: "spar-icon-download", shapes: [["path", { "d": "M12 15V3" }], ["path", { "d": "M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" }], ["path", { "d": "m7 10 5 5 5-5" }]] },
  { id: "spar-icon-upload", shapes: [["path", { "d": "M12 3v12" }], ["path", { "d": "m17 8-5-5-5 5" }], ["path", { "d": "M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" }]] },
  { id: "spar-icon-trash", shapes: [["path", { "d": "M10 11v6" }], ["path", { "d": "M14 11v6" }], ["path", { "d": "M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6" }], ["path", { "d": "M3 6h18" }], ["path", { "d": "M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2" }]] },
  { id: "spar-icon-edit", shapes: [["path", { "d": "M21.174 6.812a1 1 0 0 0-3.986-3.987L3.842 16.174a2 2 0 0 0-.5.83l-1.321 4.352a.5.5 0 0 0 .623.622l4.353-1.32a2 2 0 0 0 .83-.497z" }], ["path", { "d": "m15 5 4 4" }]] },
  { id: "spar-icon-share", shapes: [["path", { "d": "M12 2v13" }], ["path", { "d": "m16 6-4-4-4 4" }], ["path", { "d": "M4 12v8a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-8" }]] },
  { id: "spar-icon-send", shapes: [["path", { "d": "M14.536 21.686a.5.5 0 0 0 .937-.024l6.5-19a.496.496 0 0 0-.635-.635l-19 6.5a.5.5 0 0 0-.024.937l7.93 3.18a2 2 0 0 1 1.112 1.11z" }], ["path", { "d": "m21.854 2.147-10.94 10.939" }]] },
  { id: "spar-icon-print", shapes: [["path", { "d": "M6 18H4a2 2 0 0 1-2-2v-5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v5a2 2 0 0 1-2 2h-2" }], ["path", { "d": "M6 9V3a1 1 0 0 1 1-1h10a1 1 0 0 1 1 1v6" }], ["rect", { "x": "6", "y": "14", "width": "12", "height": "8", "rx": "1" }]] },
  { id: "spar-icon-search", shapes: [["path", { "d": "m21 21-4.34-4.34" }], ["circle", { "cx": "11", "cy": "11", "r": "8" }]] },
  { id: "spar-icon-filter", shapes: [["path", { "d": "M10 20a1 1 0 0 0 .553.895l2 1A1 1 0 0 0 14 21v-7a2 2 0 0 1 .517-1.341L21.74 4.67A1 1 0 0 0 21 3H3a1 1 0 0 0-.742 1.67l7.225 7.989A2 2 0 0 1 10 14z" }]] },
  { id: "spar-icon-sort-ascending", shapes: [["path", { "d": "m3 8 4-4 4 4" }], ["path", { "d": "M7 4v16" }], ["path", { "d": "M11 12h4" }], ["path", { "d": "M11 16h7" }], ["path", { "d": "M11 20h10" }]] },
  { id: "spar-icon-sort-descending", shapes: [["path", { "d": "m3 16 4 4 4-4" }], ["path", { "d": "M7 20V4" }], ["path", { "d": "M11 4h10" }], ["path", { "d": "M11 8h7" }], ["path", { "d": "M11 12h4" }]] },
  { id: "spar-icon-arrow-up-down", shapes: [["path", { "d": "m21 16-4 4-4-4" }], ["path", { "d": "M17 20V4" }], ["path", { "d": "m3 8 4-4 4 4" }], ["path", { "d": "M7 4v16" }]] },
  { id: "spar-icon-link", shapes: [["path", { "d": "M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71" }], ["path", { "d": "M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71" }]] },
  { id: "spar-icon-external-link", shapes: [["path", { "d": "M15 3h6v6" }], ["path", { "d": "M10 14 21 3" }], ["path", { "d": "M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6" }]] },
  { id: "spar-icon-ellipsis", shapes: [["circle", { "cx": "12", "cy": "12", "r": "1" }], ["circle", { "cx": "19", "cy": "12", "r": "1" }], ["circle", { "cx": "5", "cy": "12", "r": "1" }]] },
  { id: "spar-icon-ellipsis-vertical", shapes: [["circle", { "cx": "12", "cy": "12", "r": "1" }], ["circle", { "cx": "12", "cy": "5", "r": "1" }], ["circle", { "cx": "12", "cy": "19", "r": "1" }]] },
  { id: "spar-icon-menu", shapes: [["path", { "d": "M4 5h16" }], ["path", { "d": "M4 12h16" }], ["path", { "d": "M4 19h16" }]] },
  { id: "spar-icon-grip", shapes: [["circle", { "cx": "9", "cy": "12", "r": "1" }], ["circle", { "cx": "9", "cy": "5", "r": "1" }], ["circle", { "cx": "9", "cy": "19", "r": "1" }], ["circle", { "cx": "15", "cy": "12", "r": "1" }], ["circle", { "cx": "15", "cy": "5", "r": "1" }], ["circle", { "cx": "15", "cy": "19", "r": "1" }]] },
  { id: "spar-icon-pin", shapes: [["path", { "d": "M12 17v5" }], ["path", { "d": "M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z" }]] },
  { id: "spar-icon-star", shapes: [["path", { "d": "M11.525 2.295a.53.53 0 0 1 .95 0l2.31 4.679a2.123 2.123 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.736 3.638a2.123 2.123 0 0 0-.611 1.878l.882 5.14a.53.53 0 0 1-.771.56l-4.618-2.428a2.122 2.122 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.122 2.122 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a2.122 2.122 0 0 0 1.597-1.16z" }]] },
  { id: "spar-icon-heart", shapes: [["path", { "d": "M2 9.5a5.5 5.5 0 0 1 9.591-3.676.56.56 0 0 0 .818 0A5.49 5.49 0 0 1 22 9.5c0 2.29-1.5 4-3 5.5l-5.492 5.313a2 2 0 0 1-3 .019L5 15c-1.5-1.5-3-3.2-3-5.5" }]] },
  { id: "spar-icon-bookmark", shapes: [["path", { "d": "M17 3a2 2 0 0 1 2 2v15a1 1 0 0 1-1.496.868l-4.512-2.578a2 2 0 0 0-1.984 0l-4.512 2.578A1 1 0 0 1 5 20V5a2 2 0 0 1 2-2z" }]] },
  { id: "spar-icon-flag", shapes: [["path", { "d": "M4 22V4a1 1 0 0 1 .4-.8A6 6 0 0 1 8 2c3 0 5 2 7.333 2q2 0 3.067-.8A1 1 0 0 1 20 4v10a1 1 0 0 1-.4.8A6 6 0 0 1 16 16c-3 0-5-2-8-2a6 6 0 0 0-4 1.528" }]] },
  { id: "spar-icon-tag", shapes: [["path", { "d": "M12.586 2.586A2 2 0 0 0 11.172 2H4a2 2 0 0 0-2 2v7.172a2 2 0 0 0 .586 1.414l8.704 8.704a2.426 2.426 0 0 0 3.42 0l6.58-6.58a2.426 2.426 0 0 0 0-3.42z" }], ["circle", { "cx": "7.5", "cy": "7.5", "r": ".5", "fill": "currentColor" }]] },
  { id: "spar-icon-zoom-in", shapes: [["circle", { "cx": "11", "cy": "11", "r": "8" }], ["line", { "x1": "21", "x2": "16.65", "y1": "21", "y2": "16.65" }], ["line", { "x1": "11", "x2": "11", "y1": "8", "y2": "14" }], ["line", { "x1": "8", "x2": "14", "y1": "11", "y2": "11" }]] },
  { id: "spar-icon-zoom-out", shapes: [["circle", { "cx": "11", "cy": "11", "r": "8" }], ["line", { "x1": "21", "x2": "16.65", "y1": "21", "y2": "16.65" }], ["line", { "x1": "8", "x2": "14", "y1": "11", "y2": "11" }]] },
  { id: "spar-icon-maximize", shapes: [["path", { "d": "M8 3H5a2 2 0 0 0-2 2v3" }], ["path", { "d": "M21 8V5a2 2 0 0 0-2-2h-3" }], ["path", { "d": "M3 16v3a2 2 0 0 0 2 2h3" }], ["path", { "d": "M16 21h3a2 2 0 0 0 2-2v-3" }]] },
  { id: "spar-icon-minimize", shapes: [["path", { "d": "M8 3v3a2 2 0 0 1-2 2H3" }], ["path", { "d": "M21 8h-3a2 2 0 0 1-2-2V3" }], ["path", { "d": "M3 16h3a2 2 0 0 1 2 2v3" }], ["path", { "d": "M16 21v-3a2 2 0 0 1 2-2h3" }]] },
  { id: "spar-icon-chevron-up", shapes: [["path", { "d": "m18 15-6-6-6 6" }]] },
  { id: "spar-icon-chevron-down", shapes: [["path", { "d": "m6 9 6 6 6-6" }]] },
  { id: "spar-icon-chevron-left", shapes: [["path", { "d": "m15 18-6-6 6-6" }]] },
  { id: "spar-icon-chevron-right", shapes: [["path", { "d": "m9 18 6-6-6-6" }]] },
  { id: "spar-icon-chevrons-up-down", shapes: [["path", { "d": "m7 15 5 5 5-5" }], ["path", { "d": "m7 9 5-5 5 5" }]] },
  { id: "spar-icon-chevrons-left", shapes: [["path", { "d": "m11 17-5-5 5-5" }], ["path", { "d": "m18 17-5-5 5-5" }]] },
  { id: "spar-icon-chevrons-right", shapes: [["path", { "d": "m6 17 5-5-5-5" }], ["path", { "d": "m13 17 5-5-5-5" }]] },
  { id: "spar-icon-arrow-up", shapes: [["path", { "d": "m5 12 7-7 7 7" }], ["path", { "d": "M12 19V5" }]] },
  { id: "spar-icon-arrow-down", shapes: [["path", { "d": "M12 5v14" }], ["path", { "d": "m19 12-7 7-7-7" }]] },
  { id: "spar-icon-arrow-left", shapes: [["path", { "d": "m12 19-7-7 7-7" }], ["path", { "d": "M19 12H5" }]] },
  { id: "spar-icon-arrow-right", shapes: [["path", { "d": "M5 12h14" }], ["path", { "d": "m12 5 7 7-7 7" }]] },
  { id: "spar-icon-arrow-up-right", shapes: [["path", { "d": "M7 7h10v10" }], ["path", { "d": "M7 17 17 7" }]] },
  { id: "spar-icon-home", shapes: [["path", { "d": "M15 21v-8a1 1 0 0 0-1-1h-4a1 1 0 0 0-1 1v8" }], ["path", { "d": "M3 10a2 2 0 0 1 .709-1.528l7-6a2 2 0 0 1 2.582 0l7 6A2 2 0 0 1 21 10v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z" }]] },
  { id: "spar-icon-sidebar-left", shapes: [["rect", { "width": "18", "height": "18", "x": "3", "y": "3", "rx": "2" }], ["path", { "d": "M9 3v18" }]] },
  { id: "spar-icon-sidebar-right", shapes: [["rect", { "width": "18", "height": "18", "x": "3", "y": "3", "rx": "2" }], ["path", { "d": "M15 3v18" }]] },
  { id: "spar-icon-layout-grid", shapes: [["rect", { "width": "7", "height": "7", "x": "3", "y": "3", "rx": "1" }], ["rect", { "width": "7", "height": "7", "x": "14", "y": "3", "rx": "1" }], ["rect", { "width": "7", "height": "7", "x": "14", "y": "14", "rx": "1" }], ["rect", { "width": "7", "height": "7", "x": "3", "y": "14", "rx": "1" }]] },
  { id: "spar-icon-list", shapes: [["path", { "d": "M3 5h.01" }], ["path", { "d": "M3 12h.01" }], ["path", { "d": "M3 19h.01" }], ["path", { "d": "M8 5h13" }], ["path", { "d": "M8 12h13" }], ["path", { "d": "M8 19h13" }]] },
  { id: "spar-icon-list-ordered", shapes: [["path", { "d": "M11 5h10" }], ["path", { "d": "M11 12h10" }], ["path", { "d": "M11 19h10" }], ["path", { "d": "M4 4h1v5" }], ["path", { "d": "M4 9h2" }], ["path", { "d": "M6.5 20H3.4c0-1 2.6-1.925 2.6-3.5a1.5 1.5 0 0 0-2.6-1.02" }]] },
  { id: "spar-icon-table", shapes: [["path", { "d": "M12 3v18" }], ["rect", { "width": "18", "height": "18", "x": "3", "y": "3", "rx": "2" }], ["path", { "d": "M3 9h18" }], ["path", { "d": "M3 15h18" }]] },
  { id: "spar-icon-columns", shapes: [["rect", { "width": "18", "height": "18", "x": "3", "y": "3", "rx": "2" }], ["path", { "d": "M9 3v18" }], ["path", { "d": "M15 3v18" }]] },
  { id: "spar-icon-log-in", shapes: [["path", { "d": "m10 17 5-5-5-5" }], ["path", { "d": "M15 12H3" }], ["path", { "d": "M15 3h4a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2h-4" }]] },
  { id: "spar-icon-log-out", shapes: [["path", { "d": "m16 17 5-5-5-5" }], ["path", { "d": "M21 12H9" }], ["path", { "d": "M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4" }]] },
  { id: "spar-icon-file", shapes: [["path", { "d": "M6 22a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h8a2.4 2.4 0 0 1 1.704.706l3.588 3.588A2.4 2.4 0 0 1 20 8v12a2 2 0 0 1-2 2z" }], ["path", { "d": "M14 2v5a1 1 0 0 0 1 1h5" }]] },
  { id: "spar-icon-file-text", shapes: [["path", { "d": "M6 22a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h8a2.4 2.4 0 0 1 1.704.706l3.588 3.588A2.4 2.4 0 0 1 20 8v12a2 2 0 0 1-2 2z" }], ["path", { "d": "M14 2v5a1 1 0 0 0 1 1h5" }], ["path", { "d": "M10 9H8" }], ["path", { "d": "M16 13H8" }], ["path", { "d": "M16 17H8" }]] },
  { id: "spar-icon-file-plus", shapes: [["path", { "d": "M6 22a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h8a2.4 2.4 0 0 1 1.704.706l3.588 3.588A2.4 2.4 0 0 1 20 8v12a2 2 0 0 1-2 2z" }], ["path", { "d": "M14 2v5a1 1 0 0 0 1 1h5" }], ["path", { "d": "M9 15h6" }], ["path", { "d": "M12 18v-6" }]] },
  { id: "spar-icon-folder", shapes: [["path", { "d": "M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z" }]] },
  { id: "spar-icon-folder-open", shapes: [["path", { "d": "m6 14 1.5-2.9A2 2 0 0 1 9.24 10H20a2 2 0 0 1 1.94 2.5l-1.54 6a2 2 0 0 1-1.95 1.5H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H18a2 2 0 0 1 2 2v2" }]] },
  { id: "spar-icon-folder-plus", shapes: [["path", { "d": "M12 10v6" }], ["path", { "d": "M9 13h6" }], ["path", { "d": "M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z" }]] },
  { id: "spar-icon-image", shapes: [["rect", { "width": "18", "height": "18", "x": "3", "y": "3", "rx": "2", "ry": "2" }], ["circle", { "cx": "9", "cy": "9", "r": "2" }], ["path", { "d": "m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21" }]] },
  { id: "spar-icon-archive", shapes: [["rect", { "width": "20", "height": "5", "x": "2", "y": "3", "rx": "1" }], ["path", { "d": "M4 8v11a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8" }], ["path", { "d": "M10 12h4" }]] },
  { id: "spar-icon-paperclip", shapes: [["path", { "d": "m16 6-8.414 8.586a2 2 0 0 0 2.829 2.829l8.414-8.586a4 4 0 1 0-5.657-5.657l-8.379 8.551a6 6 0 1 0 8.485 8.485l8.379-8.551" }]] },
  { id: "spar-icon-database", shapes: [["ellipse", { "cx": "12", "cy": "5", "rx": "9", "ry": "3" }], ["path", { "d": "M3 5V19A9 3 0 0 0 21 19V5" }], ["path", { "d": "M3 12A9 3 0 0 0 21 12" }]] },
  { id: "spar-icon-hard-drive", shapes: [["path", { "d": "M10 16h.01" }], ["path", { "d": "M2.212 11.577a2 2 0 0 0-.212.896V18a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-5.527a2 2 0 0 0-.212-.896L18.55 5.11A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z" }], ["path", { "d": "M21.946 12.013H2.054" }], ["path", { "d": "M6 16h.01" }]] },
  { id: "spar-icon-clipboard", shapes: [["rect", { "width": "8", "height": "4", "x": "8", "y": "2", "rx": "1", "ry": "1" }], ["path", { "d": "M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2" }]] },
  { id: "spar-icon-book", shapes: [["path", { "d": "M12 5v16" }], ["path", { "d": "M20.001 19A2 2 0 0022 17V5a2 2 0 00-1.999-2L16 3.002A5 5 0 0012 5a5 5 0 00-4-2H4a2 2 0 00-2 2v12a2 2 0 001.999 2H8a5 5 0 014 2 5 5 0 014-2z" }]] },
  { id: "spar-icon-info", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["path", { "d": "M12 16v-4" }], ["path", { "d": "M12 8h.01" }]] },
  { id: "spar-icon-warning", shapes: [["path", { "d": "m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3" }], ["path", { "d": "M12 9v4" }], ["path", { "d": "M12 17h.01" }]] },
  { id: "spar-icon-error", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["line", { "x1": "12", "x2": "12", "y1": "8", "y2": "12" }], ["line", { "x1": "12", "x2": "12.01", "y1": "16", "y2": "16" }]] },
  { id: "spar-icon-success", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["path", { "d": "m16 9-5.5 5.5L8 12" }]] },
  { id: "spar-icon-help", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["path", { "d": "M9 9.5a3 2.5 0 016 0c0 2-2 2-3 3.5" }], ["path", { "d": "M12 17h.01" }]] },
  { id: "spar-icon-bell", shapes: [["path", { "d": "M10.268 21a2 2 0 0 0 3.464 0" }], ["path", { "d": "M3.262 15.326A1 1 0 0 0 4 17h16a1 1 0 0 0 .74-1.673C19.41 13.956 18 12.499 18 8A6 6 0 0 0 6 8c0 4.499-1.411 5.956-2.738 7.326" }]] },
  { id: "spar-icon-shield", shapes: [["path", { "d": "M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z" }]] },
  { id: "spar-icon-shield-check", shapes: [["path", { "d": "M20 13c0 5-3.5 7.5-7.66 8.95a1 1 0 0 1-.67-.01C7.5 20.5 4 18 4 13V6a1 1 0 0 1 1-1c2 0 4.5-1.2 6.24-2.72a1.17 1.17 0 0 1 1.52 0C14.51 3.81 17 5 19 5a1 1 0 0 1 1 1z" }], ["path", { "d": "m9 12 2 2 4-4" }]] },
  { id: "spar-icon-ban", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["path", { "d": "M4.929 4.929 19.07 19.071" }]] },
  { id: "spar-icon-loader", shapes: [["path", { "d": "M21 12a9 9 0 1 1-6.219-8.56" }]] },
  { id: "spar-icon-user", shapes: [["path", { "d": "M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2" }], ["circle", { "cx": "12", "cy": "7", "r": "4" }]] },
  { id: "spar-icon-users", shapes: [["path", { "d": "M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2" }], ["path", { "d": "M16 3.128a4 4 0 0 1 0 7.744" }], ["path", { "d": "M22 21v-2a4 4 0 0 0-3-3.87" }], ["circle", { "cx": "9", "cy": "7", "r": "4" }]] },
  { id: "spar-icon-user-circle", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["circle", { "cx": "12", "cy": "10", "r": "3" }], ["path", { "d": "M7 20.662V19a2 2 0 0 1 2-2h6a2 2 0 0 1 2 2v1.662" }]] },
  { id: "spar-icon-calendar", shapes: [["path", { "d": "M8 2v3" }], ["path", { "d": "M16 2v3" }], ["rect", { "x": "3", "y": "3", "width": "18", "height": "18", "rx": "2" }], ["path", { "d": "M3 9h18" }]] },
  { id: "spar-icon-clock", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["path", { "d": "M12 6v6l4 2" }]] },
  { id: "spar-icon-history", shapes: [["path", { "d": "M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8" }], ["path", { "d": "M3 3v5h5" }], ["path", { "d": "M12 7v5l4 2" }]] },
  { id: "spar-icon-timer", shapes: [["line", { "x1": "10", "x2": "14", "y1": "2", "y2": "2" }], ["line", { "x1": "12", "x2": "15", "y1": "14", "y2": "11" }], ["circle", { "cx": "12", "cy": "14", "r": "8" }]] },
  { id: "spar-icon-lock", shapes: [["rect", { "width": "18", "height": "11", "x": "3", "y": "11", "rx": "2", "ry": "2" }], ["path", { "d": "M7 11V7a5 5 0 0 1 10 0v4" }]] },
  { id: "spar-icon-unlock", shapes: [["rect", { "width": "18", "height": "11", "x": "3", "y": "11", "rx": "2", "ry": "2" }], ["path", { "d": "M7 11V7a5 5 0 0 1 9.9-1" }]] },
  { id: "spar-icon-key", shapes: [["path", { "d": "M2.586 17.414A2 2 0 0 0 2 18.828V21a1 1 0 0 0 1 1h3a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h1a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h.172a2 2 0 0 0 1.414-.586l.814-.814a6.5 6.5 0 1 0-4-4z" }], ["circle", { "cx": "16.5", "cy": "7.5", "r": ".5", "fill": "currentColor" }]] },
  { id: "spar-icon-eye", shapes: [["path", { "d": "M2.062 12.348a1 1 0 0 1 0-.696 10.75 10.75 0 0 1 19.876 0 1 1 0 0 1 0 .696 10.75 10.75 0 0 1-19.876 0" }], ["circle", { "cx": "12", "cy": "12", "r": "3" }]] },
  { id: "spar-icon-eye-off", shapes: [["path", { "d": "M10.733 5.076a10.744 10.744 0 0 1 11.205 6.575 1 1 0 0 1 0 .696 10.747 10.747 0 0 1-1.444 2.49" }], ["path", { "d": "M14.084 14.158a3 3 0 0 1-4.242-4.242" }], ["path", { "d": "M17.479 17.499a10.75 10.75 0 0 1-15.417-5.151 1 1 0 0 1 0-.696 10.75 10.75 0 0 1 4.446-5.143" }], ["path", { "d": "m2 2 20 20" }]] },
  { id: "spar-icon-play", shapes: [["path", { "d": "M5 5a2 2 0 0 1 3.008-1.728l11.997 6.998a2 2 0 0 1 .003 3.458l-12 7A2 2 0 0 1 5 19z" }]] },
  { id: "spar-icon-pause", shapes: [["rect", { "x": "14", "y": "3", "width": "5", "height": "18", "rx": "1" }], ["rect", { "x": "5", "y": "3", "width": "5", "height": "18", "rx": "1" }]] },
  { id: "spar-icon-stop", shapes: [["rect", { "width": "18", "height": "18", "x": "3", "y": "3", "rx": "2" }]] },
  { id: "spar-icon-skip-forward", shapes: [["path", { "d": "M21 4v16" }], ["path", { "d": "M6.029 4.285A2 2 0 0 0 3 6v12a2 2 0 0 0 3.029 1.715l9.997-5.998a2 2 0 0 0 .003-3.432z" }]] },
  { id: "spar-icon-skip-back", shapes: [["path", { "d": "M17.971 4.285A2 2 0 0 1 21 6v12a2 2 0 0 1-3.029 1.715l-9.997-5.998a2 2 0 0 1-.003-3.432z" }], ["path", { "d": "M3 20V4" }]] },
  { id: "spar-icon-volume", shapes: [["path", { "d": "M11 4.702a.705.705 0 0 0-1.203-.498L6.413 7.587A1.4 1.4 0 0 1 5.416 8H3a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h2.416a1.4 1.4 0 0 1 .997.413l3.383 3.384A.705.705 0 0 0 11 19.298z" }], ["path", { "d": "M16 9a5 5 0 0 1 0 6" }], ["path", { "d": "M19.364 18.364a9 9 0 0 0 0-12.728" }]] },
  { id: "spar-icon-volume-off", shapes: [["path", { "d": "M11 4.702a.7.7 0 0 0-1.203-.498L6.413 7.587A1.4 1.4 0 0 1 5.416 8H3a1 1 0 0 0-1 1v6a1 1 0 0 0 1 1h2.416a1.4 1.4 0 0 1 .997.413l3.383 3.384A.7.7 0 0 0 11 19.298z" }], ["path", { "d": "m16.5 14.5 5-5" }], ["path", { "d": "m16.5 9.5 5 5" }]] },
  { id: "spar-icon-mic", shapes: [["path", { "d": "M12 19v3" }], ["path", { "d": "M19 10v2a7 7 0 0 1-14 0v-2" }], ["rect", { "x": "9", "y": "2", "width": "6", "height": "13", "rx": "3" }]] },
  { id: "spar-icon-camera", shapes: [["path", { "d": "M13.997 4a2 2 0 0 1 1.76 1.05l.486.9A2 2 0 0 0 18.003 7H20a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2h1.997a2 2 0 0 0 1.759-1.048l.489-.904A2 2 0 0 1 10.004 4z" }], ["circle", { "cx": "12", "cy": "13", "r": "3" }]] },
  { id: "spar-icon-video", shapes: [["path", { "d": "m16 13 5.223 3.482a.5.5 0 0 0 .777-.416V7.87a.5.5 0 0 0-.752-.432L16 10.5" }], ["rect", { "x": "2", "y": "6", "width": "14", "height": "12", "rx": "2" }]] },
  { id: "spar-icon-music", shapes: [["path", { "d": "M21 16V3a1 1 0 0 0-1.28-.96l-10 2.917a1 1 0 0 0-.72.96V19" }], ["circle", { "cx": "18", "cy": "16", "r": "3" }], ["circle", { "cx": "6", "cy": "19", "r": "3" }]] },
  { id: "spar-icon-repeat-all", shapes: [["path", { "d": "m17 2 4 4-4 4" }], ["path", { "d": "M3 11v-1a4 4 0 0 1 4-4h14" }], ["path", { "d": "m7 22-4-4 4-4" }], ["path", { "d": "M21 13v1a4 4 0 0 1-4 4H3" }]] },
  { id: "spar-icon-shuffle", shapes: [["path", { "d": "m18 14 4 4-4 4" }], ["path", { "d": "m18 2 4 4-4 4" }], ["path", { "d": "M2 18h1.973a4 4 0 0 0 3.3-1.7l5.454-8.6a4 4 0 0 1 3.3-1.7H22" }], ["path", { "d": "M2 6h1.972a4 4 0 0 1 3.6 2.2" }], ["path", { "d": "M22 18h-6.041a4 4 0 0 1-3.3-1.8l-.359-.45" }]] },
  { id: "spar-icon-gear", shapes: [["path", { "d": "M9.671 4.136a2.34 2.34 0 0 1 4.659 0 2.34 2.34 0 0 0 3.319 1.915 2.34 2.34 0 0 1 2.33 4.033 2.34 2.34 0 0 0 0 3.831 2.34 2.34 0 0 1-2.33 4.033 2.34 2.34 0 0 0-3.319 1.915 2.34 2.34 0 0 1-4.659 0 2.34 2.34 0 0 0-3.32-1.915 2.34 2.34 0 0 1-2.33-4.033 2.34 2.34 0 0 0 0-3.831A2.34 2.34 0 0 1 6.35 6.051a2.34 2.34 0 0 0 3.319-1.915" }], ["circle", { "cx": "12", "cy": "12", "r": "3" }]] },
  { id: "spar-icon-sliders", shapes: [["path", { "d": "M10 5H3" }], ["path", { "d": "M12 19H3" }], ["path", { "d": "M14 3v4" }], ["path", { "d": "M16 17v4" }], ["path", { "d": "M21 12h-9" }], ["path", { "d": "M21 19h-5" }], ["path", { "d": "M21 5h-7" }], ["path", { "d": "M8 10v4" }], ["path", { "d": "M8 12H3" }]] },
  { id: "spar-icon-wrench", shapes: [["path", { "d": "M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.106-3.105c.32-.322.863-.22.983.218a6 6 0 0 1-8.259 7.057l-7.91 7.91a1 1 0 0 1-2.999-3l7.91-7.91a6 6 0 0 1 7.057-8.259c.438.12.54.662.219.984z" }]] },
  { id: "spar-icon-sun", shapes: [["circle", { "cx": "12", "cy": "12", "r": "4" }], ["path", { "d": "M12 2v2" }], ["path", { "d": "M12 20v2" }], ["path", { "d": "m4.93 4.93 1.41 1.41" }], ["path", { "d": "m17.66 17.66 1.41 1.41" }], ["path", { "d": "M2 12h2" }], ["path", { "d": "M20 12h2" }], ["path", { "d": "m6.34 17.66-1.41 1.41" }], ["path", { "d": "m19.07 4.93-1.41 1.41" }]] },
  { id: "spar-icon-moon", shapes: [["path", { "d": "M20.985 12.486a9 9 0 1 1-9.473-9.472c.405-.022.617.46.402.803a6 6 0 0 0 8.268 8.268c.344-.215.825-.004.803.401" }]] },
  { id: "spar-icon-globe", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }], ["path", { "d": "M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20" }], ["path", { "d": "M2 12h20" }]] },
  { id: "spar-icon-mail", shapes: [["path", { "d": "m22 7-8.991 5.727a2 2 0 0 1-2.009 0L2 7" }], ["rect", { "x": "2", "y": "4", "width": "20", "height": "16", "rx": "2" }]] },
  { id: "spar-icon-phone", shapes: [["path", { "d": "M13.832 16.568a1 1 0 0 0 1.213-.303l.355-.465A2 2 0 0 1 17 15h3a2 2 0 0 1 2 2v3a2 2 0 0 1-2 2A18 18 0 0 1 2 4a2 2 0 0 1 2-2h3a2 2 0 0 1 2 2v3a2 2 0 0 1-.8 1.6l-.468.351a1 1 0 0 0-.292 1.233 14 14 0 0 0 6.392 6.384" }]] },
  { id: "spar-icon-message", shapes: [["path", { "d": "M22 17a2 2 0 0 1-2 2H6.828a2 2 0 0 0-1.414.586l-2.202 2.202A.71.71 0 0 1 2 21.286V5a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2z" }]] },
  { id: "spar-icon-map-pin", shapes: [["path", { "d": "M20 10c0 4.993-5.539 10.193-7.399 11.799a1 1 0 0 1-1.202 0C9.539 20.193 4 14.993 4 10a8 8 0 0 1 16 0" }], ["circle", { "cx": "12", "cy": "10", "r": "3" }]] },
  { id: "spar-icon-wifi", shapes: [["path", { "d": "M12 20h.01" }], ["path", { "d": "M2 8.82a15 15 0 0 1 20 0" }], ["path", { "d": "M5 12.859a10 10 0 0 1 14 0" }], ["path", { "d": "M8.5 16.429a5 5 0 0 1 7 0" }]] },
  { id: "spar-icon-zap", shapes: [["path", { "d": "M15.914 4a1.5 1.5 0 00-2.474-1.561l-9 9A1.5 1.5 0 005.5 14h4.002a.5.5 0 01.471.666L8.086 20a1.5 1.5 0 002.475 1.56l9-9A1.5 1.5 0 0018.5 10h-3.997a.5.5 0 01-.472-.667z" }]] },
  { id: "spar-icon-lightbulb", shapes: [["path", { "d": "M15 14c.2-1 .7-1.7 1.5-2.5 1-.9 1.5-2.2 1.5-3.5A6 6 0 0 0 6 8c0 1 .2 2.2 1.5 3.5.7.7 1.3 1.5 1.5 2.5" }], ["path", { "d": "M9 18h6" }], ["path", { "d": "M10 22h4" }]] },
  { id: "spar-icon-terminal", shapes: [["path", { "d": "M12 19h8" }], ["path", { "d": "m4 17 6-6-6-6" }]] },
  { id: "spar-icon-code", shapes: [["path", { "d": "m16 18 6-6-6-6" }], ["path", { "d": "m8 6-6 6 6 6" }]] },
  { id: "spar-icon-bug", shapes: [["path", { "d": "M12 20v-9" }], ["path", { "d": "M14 7a4 4 0 0 1 4 4v3a6 6 0 0 1-12 0v-3a4 4 0 0 1 4-4z" }], ["path", { "d": "M14.12 3.88 16 2" }], ["path", { "d": "M21 21a4 4 0 0 0-3.81-4" }], ["path", { "d": "M21 5a4 4 0 0 1-3.55 3.97" }], ["path", { "d": "M22 13h-4" }], ["path", { "d": "M3 21a4 4 0 0 1 3.81-4" }], ["path", { "d": "M3 5a4 4 0 0 0 3.55 3.97" }], ["path", { "d": "M6 13H2" }], ["path", { "d": "m8 2 1.88 1.88" }], ["path", { "d": "M9 7.13V6a3 3 0 1 1 6 0v1.13" }]] },
  { id: "spar-icon-cloud", shapes: [["path", { "d": "M17.5 19H9a7 7 0 1 1 6.71-9h1.79a4.5 4.5 0 1 1 0 9Z" }]] },
  { id: "spar-icon-chart-bar", shapes: [["path", { "d": "M3 3v16a2 2 0 0 0 2 2h16" }], ["path", { "d": "M18 17V9" }], ["path", { "d": "M13 17V5" }], ["path", { "d": "M8 17v-3" }]] },
  { id: "spar-icon-chart-line", shapes: [["path", { "d": "M3 3v16a2 2 0 0 0 2 2h16" }], ["path", { "d": "m19 9-5 5-4-4-3 3" }]] },
  { id: "spar-icon-chart-pie", shapes: [["path", { "d": "M21 12c.552 0 1.005-.449.95-.998a10 10 0 0 0-8.953-8.951c-.55-.055-.998.398-.998.95v8a1 1 0 0 0 1 1z" }], ["path", { "d": "M21.21 15.89A10 10 0 1 1 8 2.83" }]] },
  { id: "spar-icon-trending-up", shapes: [["path", { "d": "M16 7h6v6" }], ["path", { "d": "m22 7-8.5 8.5-5-5L2 17" }]] },
  { id: "spar-icon-trending-down", shapes: [["path", { "d": "M16 17h6v-6" }], ["path", { "d": "m22 17-8.5-8.5-5 5L2 7" }]] },
  { id: "spar-icon-bold", shapes: [["path", { "d": "M6 12h9a4 4 0 010 8H7a1 1 0 01-1-1V5a1 1 0 011-1h7a4 4 0 010 8" }]] },
  { id: "spar-icon-italic", shapes: [["line", { "x1": "19", "x2": "10", "y1": "4", "y2": "4" }], ["line", { "x1": "14", "x2": "5", "y1": "20", "y2": "20" }], ["line", { "x1": "15", "x2": "9", "y1": "4", "y2": "20" }]] },
  { id: "spar-icon-underline", shapes: [["path", { "d": "M6 4v6a6 6 0 0 0 12 0V4" }], ["line", { "x1": "4", "x2": "20", "y1": "20", "y2": "20" }]] },
  { id: "spar-icon-align-left", shapes: [["path", { "d": "M21 5H3" }], ["path", { "d": "M15 12H3" }], ["path", { "d": "M17 19H3" }]] },
  { id: "spar-icon-align-center", shapes: [["path", { "d": "M21 5H3" }], ["path", { "d": "M17 12H7" }], ["path", { "d": "M19 19H5" }]] },
  { id: "spar-icon-align-right", shapes: [["path", { "d": "M21 5H3" }], ["path", { "d": "M21 12H9" }], ["path", { "d": "M21 19H7" }]] },
  { id: "spar-icon-text-size", shapes: [["path", { "d": "M12 4v16" }], ["path", { "d": "M4 7V5a1 1 0 0 1 1-1h14a1 1 0 0 1 1 1v2" }], ["path", { "d": "M9 20h6" }]] },
  { id: "spar-icon-sparkles", shapes: [["path", { "d": "M11.017 2.814a1 1 0 0 1 1.966 0l1.051 5.558a2 2 0 0 0 1.594 1.594l5.558 1.051a1 1 0 0 1 0 1.966l-5.558 1.051a2 2 0 0 0-1.594 1.594l-1.051 5.558a1 1 0 0 1-1.966 0l-1.051-5.558a2 2 0 0 0-1.594-1.594l-5.558-1.051a1 1 0 0 1 0-1.966l5.558-1.051a2 2 0 0 0 1.594-1.594z" }], ["path", { "d": "M20 2v4" }], ["path", { "d": "M22 4h-4" }], ["circle", { "cx": "4", "cy": "20", "r": "2" }]] },
  { id: "spar-icon-power", shapes: [["path", { "d": "M12 2v10" }], ["path", { "d": "M18.4 6.6a9 9 0 1 1-12.77.04" }]] },
  { id: "spar-icon-circle", shapes: [["circle", { "cx": "12", "cy": "12", "r": "10" }]] },
  { id: "spar-icon-square", shapes: [["rect", { "width": "18", "height": "18", "x": "3", "y": "3", "rx": "2" }]] }
];

// src/icons.ts
var SVG_NAMESPACE2 = "http://www.w3.org/2000/svg";
var ICON_SPRITE_ID = "spar-icon-sprite";
function ensureIconSprite(root) {
  const document2 = root.ownerDocument;
  if (document2.getElementById(ICON_SPRITE_ID) !== null || root.parentNode === null) {
    return;
  }
  const sprite = document2.createElementNS(SVG_NAMESPACE2, "svg");
  sprite.setAttribute("id", ICON_SPRITE_ID);
  sprite.setAttribute("class", "spar-icon-sprite");
  sprite.setAttribute("aria-hidden", "true");
  sprite.setAttribute("focusable", "false");
  sprite.setAttribute("width", "0");
  sprite.setAttribute("height", "0");
  for (const symbol of ICON_SYMBOLS) {
    const element = document2.createElementNS(SVG_NAMESPACE2, "symbol");
    element.setAttribute("id", symbol.id);
    element.setAttribute("viewBox", "0 0 24 24");
    for (const [tag, attributes] of symbol.shapes) {
      const shape = document2.createElementNS(SVG_NAMESPACE2, tag);
      for (const [name, value] of Object.entries(attributes)) {
        shape.setAttribute(name, value);
      }
      shape.setAttribute("vector-effect", "non-scaling-stroke");
      element.append(shape);
    }
    sprite.append(element);
  }
  root.after(sprite);
}

// src/renderer.ts
var Renderer = class {
  send;
  registry;
  session;
  options;
  root;
  instance;
  ended = false;
  /** The time zone last sent to Swift, in `hello` or a `timeZone` message. */
  reportedZone;
  /** Removes the focus and visibility listeners that watch for a new time zone, once they're added. */
  stopWatchingZone;
  constructor(options) {
    this.options = options;
    this.send = options.send;
    this.registry = options.registry ?? new PluginRegistry(options.plugins);
    this.root = options.root;
    this.instance = options.instance;
    options.root.classList.add("spar-root");
    ensureIconSprite(options.root);
    const embedding = options.instance === void 0 ? void 0 : { emit: options.instance.emit };
    this.session = this.newSession(embedding);
  }
  newSession(embedding) {
    const { root, send, slots, files, urls } = this.options;
    return new Session(root, send, this.registry, embedding, slots, files, urls);
  }
  /**
   * Removes everything the app rendered and forgets its nodes, strings and listeners, so nothing
   * of the app is left on the page, and starts over with an empty root, which the next frames
   * fill as a first mount does. An app's session only.
   */
  suspend() {
    if (this.instance !== void 0) {
      return;
    }
    this.session.close();
    this.session = this.newSession(void 0);
  }
  /** Sends the `hello` message Swift waits for before sending patches. */
  start() {
    const hello = {
      t: "hello",
      protocol: [FrameHeader.oldestVersion, FrameHeader.protocolVersion],
      plugins: this.registry.namespaces,
      platform: platformOf(this.root.ownerDocument.defaultView)
    };
    if (this.options.suspends === true) {
      hello["suspend"] = true;
    }
    this.reportedZone = this.currentZone();
    if (this.reportedZone !== void 0) {
      hello["timeZone"] = this.reportedZone;
    }
    this.watchTimeZone();
    if (this.instance === void 0) {
      hello["location"] = this.root.ownerDocument.defaultView?.location.hash ?? "";
    } else {
      hello["instance"] = this.instance.id;
      hello["element"] = this.instance.element;
    }
    this.send(JSON.stringify(hello));
  }
  /** The page's time zone, as an IANA name. */
  currentZone() {
    if (this.options.timeZone !== void 0) {
      return this.options.timeZone();
    }
    try {
      return Intl.DateTimeFormat().resolvedOptions().timeZone;
    } catch {
      return void 0;
    }
  }
  /**
   * Tells Swift when the page's time zone has changed since it last said. A browser has no event
   * for it, so the page looks again when its window gets the focus and when its tab becomes
   * visible: a person who travels, or changes the system's zone, comes back to the page.
   */
  watchTimeZone() {
    if (this.stopWatchingZone !== void 0) {
      return;
    }
    const document2 = this.root.ownerDocument;
    const view = document2.defaultView;
    const onVisibility = () => {
      if (document2.visibilityState === "visible") {
        this.checkTimeZone();
      }
    };
    const onFocus = () => this.checkTimeZone();
    view?.addEventListener("focus", onFocus);
    document2.addEventListener("visibilitychange", onVisibility);
    this.stopWatchingZone = () => {
      view?.removeEventListener("focus", onFocus);
      document2.removeEventListener("visibilitychange", onVisibility);
    };
  }
  checkTimeZone() {
    const zone = this.currentZone();
    if (this.ended || zone === void 0 || zone === this.reportedZone) {
      return;
    }
    this.reportedZone = zone;
    this.send(JSON.stringify({ t: "timeZone", timeZone: zone }));
  }
  /** The page is going away: URL requests the desktop app hasn't answered are answered not opened. */
  closeURLs() {
    this.session.closeURLs();
  }
  /** Sends an extension instance a new input, the JSON text of its value. */
  sendInput(json) {
    if (this.instance !== void 0 && !this.ended) {
      this.send(JSON.stringify({ t: "input", value: json }));
    }
  }
  /**
   * Ends an extension instance's session: tells Swift, and removes everything the session
   * rendered and every listener it added. Later frames are ignored.
   */
  end() {
    if (this.instance === void 0 || this.ended) {
      return;
    }
    this.ended = true;
    this.stopWatchingZone?.();
    this.stopWatchingZone = void 0;
    this.send(JSON.stringify({ t: "end" }));
    this.session.close();
    this.root.classList.remove("spar-root");
    if (this.root.getAttribute("class") === "") {
      this.root.removeAttribute("class");
    }
  }
  /**
   * Applies one frame, all or nothing.
   *
   * A frame that fails to decode, or holds any op that cannot be applied, changes nothing and is
   * reported in one `error` message. A DOM property assignment that throws is skipped and
   * reported after the rest of the frame is applied.
   *
   * @returns the errors reported, empty when the frame applied cleanly.
   */
  receive(frame) {
    if (this.ended) {
      return [];
    }
    let errors;
    try {
      const { ops, offsets } = decodeFrame(frame);
      const newStrings = this.session.validate(ops, offsets);
      errors = this.session.commit(ops, offsets, newStrings);
    } catch (error) {
      if (!(error instanceof ProtocolError)) {
        throw error;
      }
      errors = [error];
    }
    for (const error of errors) {
      this.send(JSON.stringify({ t: "error", code: error.code, offset: error.offset, detail: error.message }));
    }
    return errors;
  }
};
function platformOf(window) {
  const navigator = window?.navigator;
  const name = navigator?.userAgentData?.platform || navigator?.platform || "";
  if (name === "") {
    return "apple";
  }
  return /mac|iphone|ipad|ipod|ios/i.test(name) ? "apple" : "other";
}

// src/extensions.ts
var LoadedExtension = class {
  info;
  deliver;
  onOpen;
  sessions = /* @__PURE__ */ new Map();
  memory;
  /** Why the extension stopped, once it has crashed. */
  crashed;
  /** Called once, if the extension crashes, with the reason. */
  onCrash = () => {
  };
  /**
   * @param deliver Sends an instance's message to the extension.
   * @param onOpen Called as each instance's session opens, after its `hello`.
   */
  constructor(info, deliver, onOpen = () => {
  }) {
    this.info = info;
    this.deliver = deliver;
    this.onOpen = onOpen;
  }
  /** @internal */
  attach(memory) {
    this.memory = memory;
  }
  /** Applies a frame Swift handed over for an instance, in place in Wasm memory. */
  receive(instance, pointer, length) {
    if (this.memory !== void 0) {
      this.receiveFrame(instance, new Uint8Array(this.memory.buffer, pointer, length));
    }
  }
  /** Applies a frame for an instance. */
  receiveFrame(instance, frame) {
    const session = this.sessions.get(instance);
    if (session === void 0) {
      return;
    }
    session.renderer.receive(frame);
    session.onFrame();
  }
  /** Marks the extension crashed, failing every slot that shows it; only the first reason counts. */
  crash(reason) {
    if (this.crashed === void 0) {
      this.crashed = reason;
      this.onCrash(reason);
    }
  }
  /**
   * Opens a session for an instance: a renderer rooted at `root`, whose messages go to the
   * extension. `onFrame` is called after each frame the instance applies.
   */
  open(id, element, root, emit, onFrame) {
    const renderer = new Renderer({
      root,
      send: (message) => this.send(id, message),
      instance: { id, element, emit }
    });
    this.sessions.set(id, { renderer, onFrame });
    renderer.start();
    this.onOpen(id);
    return renderer;
  }
  /** Ends an instance's session. */
  close(id, renderer) {
    renderer.end();
    this.sessions.delete(id);
  }
  send(instance, message) {
    if (this.crashed !== void 0) {
      return;
    }
    try {
      this.deliver(instance, message);
    } catch (error) {
      this.crash(`extension ${JSON.stringify(this.info.id)} crashed: ${error instanceof Error ? error.message : String(error)}`);
    }
  }
};
var ExtensionError = class extends Error {
  name = "ExtensionError";
};
var ExtensionLoader = class {
  options;
  document;
  index;
  loads = /* @__PURE__ */ new Map();
  /** Modules start one at a time, since each finds its host object in the same global. */
  queue = Promise.resolve();
  constructor(options, document2) {
    this.options = options;
    this.document = document2;
  }
  /** The extension, loaded the first time it's asked for. */
  load(id) {
    let load = this.loads.get(id);
    if (load === void 0) {
      load = this.fetchAndStart(id);
      this.loads.set(id, load);
    }
    return load;
  }
  async fetchAndStart(id) {
    const name = JSON.stringify(id);
    const origin = this.document.defaultView?.location.origin;
    const indexURL = new URL(this.options.index, this.document.baseURI);
    if (indexURL.origin !== origin) {
      throw new ExtensionError(`the extension index ${indexURL.href} isn't on the page's origin`);
    }
    this.index ??= fetch(indexURL).then(async (response2) => {
      if (!response2.ok) {
        throw new ExtensionError(`the extension index didn't load: ${response2.status}`);
      }
      return await response2.json();
    });
    const entry = Object.hasOwn(await this.index, id) ? (await this.index)[id] : void 0;
    if (entry === void 0 || typeof entry.module !== "string" || typeof entry.sha256 !== "string") {
      throw new ExtensionError(`extension ${name} isn't in the extension index`);
    }
    const moduleURL = new URL(entry.module, indexURL);
    if (moduleURL.origin !== origin) {
      throw new ExtensionError(`extension ${name}'s module isn't on the page's origin`);
    }
    const response = await fetch(moduleURL);
    if (!response.ok) {
      throw new ExtensionError(`extension ${name}'s module didn't load: ${response.status}`);
    }
    const bytes = await response.arrayBuffer();
    if (await sha256(bytes) !== entry.sha256.toLowerCase()) {
      throw new ExtensionError(`extension ${name}'s module doesn't match its SHA-256 in the extension index`);
    }
    const module = await WebAssembly.compile(bytes);
    const start2 = this.queue.then(() => this.start(id, module));
    this.queue = start2.catch(() => {
    });
    return start2;
  }
  /** Instantiates a module with a host object of its own, and checks what it says it is. */
  async start(id, module) {
    const name = JSON.stringify(id);
    let loaded;
    let info;
    const bridge = {
      connectExtension(text, onMessage) {
        info = text;
        loaded = new LoadedExtension(parseInfo(text), onMessage);
      },
      receive(instance2, pointer, length) {
        loaded?.receive(instance2, pointer, length);
      }
    };
    const global = globalThis;
    const previous = global.__sparHost;
    global.__sparHost = bridge;
    let instance;
    try {
      ({ instance } = await this.options.instantiate(module));
    } catch (error) {
      throw new ExtensionError(`extension ${name} didn't start: ${error instanceof Error ? error.message : String(error)}`);
    } finally {
      global.__sparHost = previous;
    }
    if (loaded === void 0 || info === void 0) {
      throw new ExtensionError(`extension ${name}'s module isn't a Spar extension`);
    }
    checkInfo(id, loaded.info, "module");
    const memory = instance.exports["memory"];
    if (!(memory instanceof WebAssembly.Memory)) {
      throw new ExtensionError(`extension ${name}'s module exports no memory`);
    }
    loaded.attach(memory);
    return loaded;
  }
};
function checkInfo(id, info, what) {
  const name = JSON.stringify(id);
  if (info.id !== id) {
    throw new ExtensionError(`extension ${name}'s ${what} is extension ${JSON.stringify(info.id)}`);
  }
  const [low, high] = info.protocol;
  const [oldest, newest] = [FrameHeader.oldestVersion, FrameHeader.protocolVersion];
  if (high < oldest || low > newest) {
    throw new ExtensionError(
      `extension ${name} speaks protocol ${low}...${high}, but this app speaks ${oldest}...${newest}`
    );
  }
}
function parseInfo(text) {
  const value = JSON.parse(text);
  return {
    id: typeof value.id === "string" ? value.id : "",
    protocol: Array.isArray(value.protocol) && value.protocol.length === 2 ? value.protocol : [0, 0],
    elements: Array.isArray(value.elements) ? value.elements.filter((element) => typeof element === "string") : []
  };
}
async function sha256(bytes) {
  if (globalThis.crypto?.subtle === void 0) {
    throw new ExtensionError("this page isn't a secure context, so it can't check extensions' hashes");
  }
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}
var SLOT_NAME = /^([a-z][a-z0-9-]*)\/([a-z][a-z0-9-]*)$/;
var Switchboard = class {
  source;
  slots = /* @__PURE__ */ new Map();
  nextID = 1;
  /** With no source, the page loads no extensions, and every slot fails. */
  constructor(source) {
    this.source = source;
  }
  update(states) {
    queueMicrotask(() => {
      for (const state of states) {
        this.apply(state);
      }
    });
  }
  apply(state) {
    const slot = this.slots.get(state.element);
    if (slot !== void 0 && slot.name !== state.name) {
      this.remove(state.element, slot);
    }
    if (state.name === null) {
      return;
    }
    if (slot !== void 0 && slot.name === state.name) {
      if (slot.input !== state.input) {
        slot.input = state.input;
        if (state.input !== null) {
          slot.renderer?.sendInput(state.input);
        }
      }
      return;
    }
    this.add(state.element, state.name, state.input);
  }
  add(element, name, input) {
    const root = element.ownerDocument.createElement("div");
    root.className = "spar-extension-root";
    element.append(root);
    const slot = { id: `x${this.nextID++}`, name, input, root, status: "loading", gone: false };
    this.slots.set(element, slot);
    status(element, "loading");
    const match = SLOT_NAME.exec(name);
    if (match === null) {
      this.fail(element, slot, `${JSON.stringify(name)} isn't an extension element: it must be <extension id>/<element>`);
      return;
    }
    const [, id = "", elementName = ""] = match;
    if (this.source === void 0) {
      this.fail(element, slot, `this page loads no extensions, so it can't show ${JSON.stringify(name)}`);
      return;
    }
    this.source.load(id).then(
      (extension) => {
        if (slot.gone) {
          return;
        }
        if (extension.crashed !== void 0) {
          this.fail(element, slot, extension.crashed);
          return;
        }
        if (!extension.info.elements.includes(elementName)) {
          this.fail(element, slot, `extension ${JSON.stringify(id)} has no element ${JSON.stringify(elementName)}`);
          return;
        }
        this.watchCrash(extension);
        slot.extension = extension;
        slot.renderer = extension.open(
          slot.id,
          name,
          root,
          (json) => queueMicrotask(() => element.dispatchEvent(new CustomEvent("spar-extension-event", { detail: json }))),
          () => {
            if (slot.status === "loading") {
              slot.status = "ready";
              status(element, "ready");
            }
          }
        );
        if (slot.input !== null) {
          slot.renderer.sendInput(slot.input);
        }
      },
      (error) => {
        if (!slot.gone) {
          this.fail(element, slot, error instanceof Error ? error.message : String(error));
        }
      }
    );
  }
  /** Once per extension: a crash fails every slot that shows it. */
  watched = /* @__PURE__ */ new WeakSet();
  watchCrash(extension) {
    if (this.watched.has(extension)) {
      return;
    }
    this.watched.add(extension);
    extension.onCrash = (reason) => {
      for (const [element, slot] of this.slots) {
        if (slot.extension === extension) {
          this.fail(element, slot, reason);
        }
      }
    };
  }
  fail(element, slot, reason) {
    if (slot.status === "failed") {
      return;
    }
    slot.status = "failed";
    status(element, `failed: ${reason}`);
  }
  remove(element, slot) {
    slot.gone = true;
    this.slots.delete(element);
    if (slot.extension !== void 0 && slot.renderer !== void 0) {
      slot.extension.close(slot.id, slot.renderer);
    }
    slot.root.remove();
  }
};
function status(element, value) {
  queueMicrotask(() => element.dispatchEvent(new CustomEvent("spar-extension-status", { detail: value })));
}

// src/host.ts
async function startSpar(options) {
  let deliver;
  let memory;
  let renderer;
  const host = {
    logRenders: options.logRenders ?? false,
    ...options.assets === void 0 ? {} : { assets: options.assets },
    connect(onMessage) {
      deliver = onMessage;
    },
    receive(pointer, length) {
      if (renderer === void 0 || memory === void 0) {
        throw new Error("Spar sent a frame before the renderer started");
      }
      renderer.receive(new Uint8Array(memory.buffer, pointer, length));
    }
  };
  globalThis.__sparHost = host;
  const { instance } = await options.load();
  const exported = instance.exports["memory"];
  if (!(exported instanceof WebAssembly.Memory)) {
    throw new Error("the Wasm module exports no memory");
  }
  memory = exported;
  const send = deliver;
  if (send === void 0) {
    throw new Error("the app didn't connect to the host; is it a Spar App?");
  }
  const loader = options.extensions === void 0 ? void 0 : new ExtensionLoader(options.extensions, options.root.ownerDocument);
  renderer = new Renderer({
    root: options.root,
    send,
    slots: new Switchboard(loader),
    ...options.registry === void 0 ? {} : { registry: options.registry },
    ...options.plugins === void 0 ? {} : { plugins: options.plugins }
  });
  renderer.start();
  return renderer;
}

// src/browser-entry.ts
function settings() {
  const text = document.getElementById("spar-page")?.textContent;
  if (text === void 0 || text === null) {
    throw new Error("the page has no #spar-page settings");
  }
  return JSON.parse(text);
}
function fromPage(url) {
  return new URL(url, document.baseURI).href;
}
async function start() {
  const root = document.getElementById("app");
  if (root === null) {
    throw new Error("the page has no #app element");
  }
  const page = settings();
  const plugins = {};
  for (const [namespace, url] of Object.entries(page.plugins ?? {})) {
    plugins[namespace] = fromPage(url);
  }
  const assets = page.assets === void 0 ? void 0 : await (await fetch(fromPage(page.assets))).text();
  await startSpar({
    root,
    ...assets === void 0 ? {} : { assets },
    load: () => init({ module: fetch(fromPage(page.module)) }),
    plugins,
    logRenders: page.logRenders ?? false,
    ...page.extensions === void 0 ? {} : { extensions: { index: fromPage(page.extensions), instantiate: (module) => init({ module }) } }
  });
}
start().catch((error) => console.error("[Spar]", error));
