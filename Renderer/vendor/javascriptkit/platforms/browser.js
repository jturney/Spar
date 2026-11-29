// @ts-check
import { MODULE_PATH } from "../instantiate.js"
import { WASI, lineBuffered, useStdio, useArgs, useEnviron, useClock, usePoll, useProc, useRandom } from 'uwasi';
import { browserMainThreadSleep, createUwasi } from './uwasi.js';
const uwasiRuntime = { WASI, lineBuffered, useStdio, useArgs, useEnviron, useClock, usePoll, useProc, useRandom };


/** @type {import('./browser.d.ts').defaultBrowserSetup} */
export async function defaultBrowserSetup(options) {
    const args = options.args ?? []
    const onStdoutLine = options.onStdoutLine ?? ((line) => console.log(line))
    const onStderrLine = options.onStderrLine ?? ((line) => console.error(line))
    const { wasi } = createUwasi(uwasiRuntime, {
        modulePath: MODULE_PATH,
        args,
        onStdoutLine,
        onStderrLine,
        sleep: browserMainThreadSleep(),
    })

    return {
        module: options.module,
        wasi,
    }
}
