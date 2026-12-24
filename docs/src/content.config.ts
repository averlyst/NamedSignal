import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { defineCollection } from "astro:content";
import type { Loader } from "astro/loaders";
import { docsLoader, i18nLoader } from "@astrojs/starlight/loaders";
import { docsSchema, i18nSchema } from "@astrojs/starlight/schema";

/** Loads the repository's CHANGELOG.md, for src/pages/additional-info/changelog.astro. */
function changelogLoader(): Loader {
	return {
		name: "changelog",
		async load({ config, store, watcher, renderMarkdown }) {
			const file = fileURLToPath(new URL("../CHANGELOG.md", config.root));
			async function load() {
				const text = await readFile(file, "utf8");
				// The page has its own title
				const body = text.replace(/^[\s\S]*?^# .+$/m, "").trim();
				store.set({ id: "changelog", data: {}, body, rendered: await renderMarkdown(body) });
			}

			await load();
			watcher?.add(file);
			watcher?.on("change", (path) => {
				if (path.replaceAll("\\", "/") === file.replaceAll("\\", "/")) void load();
			});
		},
	};
}

export const collections = {
	docs: defineCollection({ loader: docsLoader(), schema: docsSchema() }),
	i18n: defineCollection({ loader: i18nLoader(), schema: i18nSchema() }),
	changelog: defineCollection({ loader: changelogLoader() }),
};
