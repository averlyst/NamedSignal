// @ts-check
import { defineConfig } from "astro/config";
import { satteri } from "@astrojs/markdown-satteri";
import starlight from "@astrojs/starlight";
import avurasoftTheme from "@avurasoft/starlight-theme";

// Deployed to GitHub Pages, served at https://docs.averlyst.dev/NamedSignal/.
// Styling, fonts and navigation behavior come from @avurasoft/starlight-theme.
export default defineConfig({
	site: "https://docs.averlyst.dev",
	base: "/NamedSignal",
	markdown: {
		// `## Heading {#custom-id}`
		processor: satteri({ features: { headingAttributes: true } }),
	},
	integrations: [
		starlight({
			title: "NamedSignal",
			description: "A signal implementation for Luau with a nice balance of ergonomics, performance, and features.",
			logo: { src: "./src/assets/logo.png", alt: "" },
			favicon: "/favicon.ico",
			social: [
				{ icon: "github", label: "GitHub", href: "https://github.com/averlyst/NamedSignal" },
				{ icon: "comment", label: "DevForum", href: "https://devforum.roblox.com/t/4341837" },
			],
			editLink: {
				baseUrl: "https://github.com/averlyst/NamedSignal/edit/main/docs/",
			},
			lastUpdated: true,
			plugins: [
				avurasoftTheme({
					disclaimer:
						"Released under the MIT License. Copyright © 2026 Averlyst. NamedSignal is an independent project. It is not affiliated with, endorsed by, or sponsored by Roblox Corporation or any library it is compared to.",
				}),
			],
			sidebar: [
				{
					label: "Getting Started",
					items: ["getting-started/introduction", "getting-started/installation", "getting-started/quick-start"],
				},
				{
					label: "API Reference",
					items: ["api-reference/api-overview", "api-reference/deferred-mutations"],
				},
				{
					label: "Additional Info",
					items: [
						"additional-info/performance",
						"additional-info/benchmarks",
						"additional-info/gotchas",
						"additional-info/gohans-certification",
						// Not a content page, see src/pages/additional-info/changelog.astro
						{ label: "Changelog", link: "/additional-info/changelog/" },
						"additional-info/future-considerations",
					],
				},
			],
		}),
	],
});
