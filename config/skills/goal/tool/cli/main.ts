#!/usr/bin/env bun
import { decide } from "../core/decide"
import { defaultDeps, run } from "./app"

process.exit(run(process.argv.slice(2), defaultDeps(decide)))
