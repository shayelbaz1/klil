import { defineConfig } from 'vite'
// Served from the root of klil.us
export default defineConfig({ build: { rolldownOptions: { input: ['index.html', 'en/index.html'] } } })
