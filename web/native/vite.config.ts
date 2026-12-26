/** `npm run build:native`: the rules as one script for the app, and their Swift side. */
import { mkdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { defineConfig } from 'vite'
import { readRules, toSwift } from './swift.ts'

const web = join(import.meta.dirname, '..'), build = join(web, '../build')

export default defineConfig({
  root: web,
  publicDir: false,
  build: { target: 'safari17', outDir: join(build, 'rules'), emptyOutDir: true, lib: { entry: 'src/native/main.ts', formats: ['iife'], name: 'rules', fileName: () => 'rules.js' } },
  plugins: [{
    name: 'swift-side',
    writeBundle() {
      mkdirSync(join(build, 'rule-types'), { recursive: true })
      writeFileSync(join(build, 'rule-types/RuleTypes.swift'), toSwift(readRules(join(web, 'src/native/rules.ts'))))
    },
  }],
})
