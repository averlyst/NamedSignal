--[[
	The package manifest for every package manager. pkgtool generates `wally.toml`, `pesde.toml` and `ember.toml`
	from it.

	* Publish: `pkgtool publish` (rehearse with `--dry-run`). Releases do this from CI, see `.lute/release.luau`.
	* Install dev dependencies: `pkgtool install` (uses `devManager`).

	https://github.com/AvuraSoft/package-tool
]]

-- `:: any` keeps the new type solver from rejecting the function itself; the annotation still checks the manifest
const defineConfig: typeof(require("@pkgtool/config")) = function(config)
	return config
end :: any

return defineConfig({
	name = "averlyst/namedsignal",
	version = "2.3.5",
	license = "MIT",
	description = "A signal implementation with a nice balance of ergonomics, performance, and features.",
	authors = { "averlyst" },
	repository = "https://github.com/averlyst/NamedSignal",
	publish = true,
	devManager = "pesde",

	wally = {
		-- The Wally package predates the move to the averlyst scope
		name = "nowoshire/namedsignal" :: any,
		realm = "shared",
		homepage = "https://docs.averlyst.dev/NamedSignal/",

		-- `include` isn't an allowlist on its own: exclude everything, then include what to package
		exclude = { "*" },
		include = {
			"src",
			"src/**",
			"default.project.json",
			"LICENSE",
			"README.md",
		},
	},

	ember = {
		homepage = "https://docs.averlyst.dev/NamedSignal/",
		target = {
			environment = "roblox",
			main = "src/init.luau",
			includes = {
				"README.md",
				"LICENSE",
				"src/**",
			},
		},
	},

	pesde = {
		target = {
			environment = "roblox",
			lib = "src/init.luau",
			build_files = { "src" },
		},
		includes = {
			"README.md",
			"LICENSE",
			"src/**",
		},
		scripts = {
			roblox_sync_config_generator = ".pesde/scripts/roblox_sync_config_generator.luau",
			sourcemap_generator = ".pesde/scripts/sourcemap_generator.luau",
		},
		dev_dependencies = {
			scripts = { name = "pesde/scripts_rojo", version = "^0.2.0", target = "lune" },
			rojo = { name = "pesde/rojo", version = "^7.5.1", target = "lune" },
		},
		engines = {
			pesde = "^0.7.0",
			lune = "^0.10.2",
		},
	},
})
