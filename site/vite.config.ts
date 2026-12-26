import { defineConfig } from 'vite'
// GitHub Pages serves the project under /klil/
export default defineConfig({ base: '/klil/', build: { rolldownOptions: { input: ['index.html', 'en/index.html'] } } })
