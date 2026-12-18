import { defineConfig, loadEnv } from 'vite'
import vue from '@vitejs/plugin-vue'

export default defineConfig(({ mode }) => {
  const origin = loadEnv(mode, '.', 'MISSIONBOOK_').MISSIONBOOK_SITE_ORIGIN?.trim()
  if (!origin) return { plugins: [vue()] }

  const site = new URL(origin)
  if (
    site.protocol !== 'https:' ||
    site.username || site.password ||
    site.pathname !== '/' || site.search || site.hash
  ) {
    throw new Error('MISSIONBOOK_SITE_ORIGIN must be an HTTPS origin without a path')
  }

  return {
    plugins: [
      vue(),
      {
        name: 'missionbook-social-preview',
        transformIndexHtml: {
          order: 'post',
          handler: (html) => ({
            html: html.replace(
              'content="/images/missionbook-cover.jpg"',
              `content="${new URL('/images/missionbook-cover.jpg', site).href}"`,
            ),
            tags: [
              { tag: 'link', attrs: { rel: 'canonical', href: site.href } },
              { tag: 'meta', attrs: { property: 'og:url', content: site.href } },
            ],
          }),
        },
      },
    ],
  }
})
