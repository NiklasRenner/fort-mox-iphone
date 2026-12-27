import { spawn } from 'node:child_process'
import { createInterface } from 'node:readline'
import type { Bridge } from '../src/phone/db.ts'

/** The app's own database and git code on a computer (tools/bridge.cpp), over its standard input and output. */
export function startBridge(program: string, files: string[]): Bridge & { save(file: string): Promise<string>; restore(file: string): Promise<string>; git(request: string): Promise<string>; stop(): void; kill(): void } {
  const child = spawn(program, files, { stdio: ['pipe', 'pipe', 'inherit'] })
  const waiting: { done: (s: string) => void; failed: (e: Error) => void }[] = []
  createInterface({ input: child.stdout }).on('line', (line) => {
    const { done, failed } = waiting.shift()!
    if (line.startsWith('ok ')) done(line.slice(3))
    else failed(new Error(line.slice(6)))
  })
  child.on('exit', (code) => waiting.splice(0).forEach((w) => w.failed(new Error(`the bridge stopped (${code})`))))
  child.stdin.on('error', () => {}) // it stopped while we were writing; 'exit' tells
  const ask = (kind: string) => (request: string) => new Promise<string>((done, failed) => {
    if (child.killed || child.exitCode !== null) return failed(new Error('the bridge has stopped'))
    waiting.push({ done, failed })
    child.stdin.write(`${kind} ${request}\n`)
  })
  return { query: ask('query'), change: ask('change'), save: ask('save'), restore: ask('restore'), git: ask('git'), stop: () => child.kill(), kill: () => child.kill('SIGKILL') }
}
