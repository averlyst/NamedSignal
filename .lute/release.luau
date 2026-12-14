--[[
	Prepares a release: sets the version in `default.pkg.luau` and `src/init.luau`'s header comment, moves the `[Unreleased]` changelog entries under the
	new version, commits, and tags the commit. Pushing the tag starts `.github/workflows/release.yml`, which builds
	`Signal.rbxm`, creates the GitHub release and publishes to Wally, pesde and Ember.

	Usage, from the repository root:
		lute run release <version> [--dry-run] [--push]

	* `<version>` is a SemVer version, with or without a leading `v` (`2.4.0`, `v3.0.0-rc.1`).
	* `--dry-run` runs the checks and prints the changes without writing, committing or tagging anything.
	* `--push` pushes `main` and the tag to `origin` in one atomic push. Without it, the push command is printed.

	Steps:
	1. Checks that the working tree is clean, `main` is checked out and up to date with `origin/main`, the version is
	   newer than the manifest's, and the tag doesn't exist locally or on `origin`.
	2. Checks the package: `stylua --check`, `rojo build`, `pkgtool install` (pesde needs its lockfile to publish)
	   and `pkgtool publish --dry-run`, which validates the manifest and rehearses each manager's publish.
	3. Sets the manifest's version with `pkgtool version set`, and the `v<version>` line in `src/init.luau`'s header
	   comment.
	4. In `CHANGELOG.md`, adds a `## [<version>] - <today>` heading under `## [Unreleased]` (so the entries move to
	   the new version and `[Unreleased]` is left empty), points the `[unreleased]` link at `v<version>...HEAD` and
	   adds a link for the new version.
	5. Commits the three files as `chore(release): v<version>` and creates an annotated tag `v<version>`.

	Releases are cut on `main`, so merge `main` back into `dev` afterwards to pick up the release commit.

	If a step fails after the files are written, nothing is committed; `git checkout -- CHANGELOG.md default.pkg.luau
	src/init.luau` undoes the edits.
]]

const fs = require("@std/fs")
const process = require("@std/process")

const manifest = require("../default.pkg")

-- Constants --
const MANIFEST_FILE = "default.pkg.luau"
const CHANGELOG_FILE = "CHANGELOG.md"
const SOURCE_FILE = "src/init.luau"
const PROJECT_FILE = "default.project.json"
const BUILD_FILE = "Signal.rbxm"
const BRANCH = "main"
const REMOTE = "origin"
const USAGE = "usage: lute run release <version> [--dry-run] [--push]"

-- Functions --

const function fail(message: string): never
	print(`release: {message}`)
	process.exit(1)
	error("unreachable")
end

const function trimEnd(text: string): string
	return (string.gsub(text, "%s+$", ""))
end

--- Runs a command, returning its trimmed stdout, or failing with its output
const function run(args: { string }): string
	const result = process.run(args)
	if not result.ok then
		fail(
			`'{table.concat(args, " ")}' failed (exit code {result.exitcode}):\n{trimEnd(result.stdout .. result.stderr)}`
		)
	end

	return trimEnd(result.stdout)
end

const function splitLines(source: string): { string }
	const lines: { string } = {}
	for line in string.gmatch(source .. "\n", "([^\n]*)\n") do
		table.insert(lines, line)
	end

	return lines
end

--- Parses `MAJOR.MINOR.PATCH[-prerelease][+build]`, returning nil for anything else
const function parseVersion(version: string): (number?, number?, number?, string?)
	const major, minor, patch, rest = string.match(version, "^(%d+)%.(%d+)%.(%d+)(.*)$")
	if not (major and minor and patch and rest) then
		return nil, nil, nil, nil
	end

	const prerelease = string.match(rest, "^%-([%w%.%-]+)")
	const build = string.match(rest, "^%-[%w%.%-]+(%+.*)$") or string.match(rest, "^(%+.*)$")
	if rest ~= "" and not (prerelease or build) then
		return nil, nil, nil, nil
	end
	if build and not string.find(build, "^%+[%w%.%-]+$") then
		return nil, nil, nil, nil
	end

	return tonumber(major), tonumber(minor), tonumber(patch), prerelease
end

--- Whether `a` is newer than `b`, comparing only MAJOR.MINOR.PATCH, so `1.0.0` is newer than `1.0.0-rc.1`
const function isNewer(a: string, b: string): boolean
	const aMajor, aMinor, aPatch = parseVersion(a)
	const bMajor, bMinor, bPatch, bPrerelease = parseVersion(b)
	if not (aMajor and aMinor and aPatch and bMajor and bMinor and bPatch) then
		return false
	end

	if aMajor ~= bMajor then
		return aMajor > bMajor
	elseif aMinor ~= bMinor then
		return aMinor > bMinor
	elseif aPatch ~= bPatch then
		return aPatch > bPatch
	end

	-- Same core: newer only when replacing a pre-release (`2.0.0-rc.1` -> `2.0.0` or `2.0.0-rc.2`), never a release
	return a ~= b and bPrerelease ~= nil
end

--[[
	Moves the `[Unreleased]` entries under a new `## [<version>] - <date>` heading and updates the link definitions.

	@return The new changelog, and the link line for the new version (nil when there's no `[unreleased]` link)
]]
const function releaseChangelog(source: string, version: string, date: string): (string, string?)
	const lines = splitLines(source)

	-- Find the [Unreleased] section and the heading after it
	local unreleasedIndex: number? = nil
	local nextHeadingIndex: number? = nil
	for i, line in lines do
		if string.find(line, "^## ") then
			if unreleasedIndex then
				nextHeadingIndex = i
				break
			elseif string.find(string.lower(line), "^## %[unreleased%]") then
				unreleasedIndex = i
			end
		end
	end

	if not unreleasedIndex then
		fail(`no '## [Unreleased]' heading in {CHANGELOG_FILE}`)
	end
	const startIndex = unreleasedIndex :: number

	-- The section must have entries (link definitions and blank lines don't count)
	local hasEntries = false
	for i = startIndex + 1, (nextHeadingIndex or #lines + 1) - 1 do
		const line = lines[i]
		if not string.find(line, "^%s*$") and not string.find(line, "^%[[^%]]+%]: ") then
			hasEntries = true
			break
		end
	end

	if not hasEntries then
		fail(`'## [Unreleased]' in {CHANGELOG_FILE} has no entries to release`)
	end

	if string.find(source, `\n## [{version}]`, 1, true) then
		fail(`{CHANGELOG_FILE} already has a '## [{version}]' section`)
	end

	const previousVersion = if nextHeadingIndex then string.match(lines[nextHeadingIndex], "^## %[([^%]]+)%]") else nil

	-- Find the [unreleased] link, and drop it and any existing link for this version (both are rewritten below)
	local repoUrl: string? = nil
	const versionLabel = `[{version}]:`
	const kept: { string } = {}
	for _, line in lines do
		if string.find(string.lower(line), "^%[unreleased%]:") then
			repoUrl = string.match(line, "^%[[^%]]+%]:%s*(https?://[^/%s]+/[^/%s]+/[^/%s]+)")
		elseif string.sub(line, 1, #versionLabel) ~= versionLabel then
			table.insert(kept, line)
		end
	end

	-- Insert the new heading right under [Unreleased], which leaves [Unreleased] empty
	table.insert(kept, startIndex + 1, "")
	table.insert(kept, startIndex + 2, `## [{version}] - {date}`)

	-- Drop trailing blank lines, then put the new links first in the link block
	while #kept > 0 and string.find(kept[#kept], "^%s*$") do
		table.remove(kept)
	end

	local versionLink: string? = nil
	if repoUrl then
		versionLink = if previousVersion
			then `[{version}]: {repoUrl}/compare/v{previousVersion}...v{version}`
			else `[{version}]: {repoUrl}/releases/tag/v{version}`
		const newLinks = { `[unreleased]: {repoUrl}/compare/v{version}...HEAD`, versionLink :: string }

		-- The link block starts at the first link definition after the last heading
		local lastHeading = 0
		for i, line in kept do
			if string.find(line, "^## ") then
				lastHeading = i
			end
		end

		local blockStart: number? = nil
		for i = lastHeading + 1, #kept do
			if string.find(kept[i], "^%[[^%]]+%]: ") then
				blockStart = i
				break
			end
		end

		if blockStart then
			for offset, link in newLinks do
				table.insert(kept, blockStart + offset - 1, link)
			end
		else
			table.insert(kept, "")
			for _, link in newLinks do
				table.insert(kept, link)
			end
		end
	end

	return table.concat(kept, "\n") .. "\n", versionLink
end

--- Replaces the `v<version>` line in the source's top header comment, returning nil when it has none
const function setSourceVersion(source: string, version: string): string?
	const headerEnd = string.find(source, "]]", 1, true)
	if not string.find(source, "^%-%-%[%[") or not headerEnd then
		return nil
	end

	const header, count = string.gsub(
		string.sub(source, 1, headerEnd - 1),
		"\n([ \t]*)v%d+%.%d+%.%d+[%w%.%-%+]*\n",
		`\n%1v{version}\n`,
		1
	)
	if count == 0 then
		return nil
	end

	return header .. string.sub(source, headerEnd)
end

-- Main --
const args = { select(2, ...) }
local version: string? = nil
local dryRun = false
local push = false
for _, arg in args do
	if arg == "--dry-run" then
		dryRun = true
	elseif arg == "--push" then
		push = true
	elseif string.sub(arg, 1, 1) == "-" or version then
		fail(`unexpected argument '{arg}'\n{USAGE}`)
	else
		version = if string.sub(arg, 1, 1) == "v" then string.sub(arg, 2) else arg
	end
end

if not version then
	fail(`missing version\n{USAGE}`)
end
const newVersion = version :: string
const tag = `v{newVersion}`

if parseVersion(newVersion) == nil then
	fail(`'{newVersion}' is not a SemVer version (MAJOR.MINOR.PATCH[-prerelease][+build])`)
end

-- 1. Repository checks
print("checking the repository...")
if not fs.exists(MANIFEST_FILE) or not fs.exists(CHANGELOG_FILE) then
	fail("run this from the repository root")
end

const branch = run({ "git", "rev-parse", "--abbrev-ref", "HEAD" })
if branch ~= BRANCH then
	fail(`releases are made from '{BRANCH}', but '{branch}' is checked out`)
end

const status = run({ "git", "status", "--porcelain" })
if status ~= "" then
	fail(`the working tree has uncommitted changes:\n{status}`)
end

run({ "git", "fetch", "--quiet", REMOTE, BRANCH })
const behind = run({ "git", "rev-list", "--count", `HEAD..{REMOTE}/{BRANCH}` })
if behind ~= "0" then
	fail(`'{BRANCH}' is {behind} commit(s) behind '{REMOTE}/{BRANCH}'; pull first`)
end

if process.run({ "git", "rev-parse", "--quiet", "--verify", `refs/tags/{tag}` }).ok then
	fail(`tag '{tag}' already exists locally (delete it with 'git tag -d {tag}')`)
end

if run({ "git", "ls-remote", "--tags", REMOTE, `refs/tags/{tag}` }) ~= "" then
	fail(`tag '{tag}' already exists on '{REMOTE}' (delete it with 'git push {REMOTE} :refs/tags/{tag}')`)
end

const currentVersion: string = manifest.version
if not isNewer(newVersion, currentVersion) then
	fail(`{newVersion} is not newer than the manifest's version {currentVersion}`)
end

-- 2. Package checks, before anything is written
print("checking formatting...")
run({ "stylua", "--check", "src", ".lute", MANIFEST_FILE })

print(`building {BUILD_FILE}...`)
run({ "rojo", "build", PROJECT_FILE, "--output", BUILD_FILE })

-- pesde refuses to publish without an up-to-date lockfile, so install first (generates the gitignored pesde.toml)
print("installing dev dependencies (pkgtool install)...")
run({ "pkgtool", "install" })

print("rehearsing the publish (pkgtool publish --dry-run)...")
run({ "pkgtool", "publish", "--dry-run" })

-- 3-4. Edits
const date = os.date("%Y-%m-%d")
const newChangelog, versionLink = releaseChangelog(fs.readFileToString(CHANGELOG_FILE), newVersion, date)
const newSource = setSourceVersion(fs.readFileToString(SOURCE_FILE), newVersion)
if not newSource then
	fail(`no 'v<version>' line in {SOURCE_FILE}'s header comment`)
end

print(`{MANIFEST_FILE}: version {currentVersion} -> {newVersion}`)
print(`{SOURCE_FILE}: header version -> v{newVersion}`)
print(`{CHANGELOG_FILE}: [Unreleased] -> [{newVersion}] - {date}`)
if versionLink then
	print(`{CHANGELOG_FILE}: added link {versionLink}`)
else
	print(`{CHANGELOG_FILE}: no '[unreleased]: <url>' link found, so no links were updated`)
end

const pushCommand = `git push --atomic {REMOTE} {BRANCH} {tag}`
if dryRun then
	print(`dry run: would commit, tag {tag}{if push then ` and run '{pushCommand}'` else ""}`)
	process.exit(0)
end

run({ "pkgtool", "version", "set", newVersion })
fs.writeStringToFile(CHANGELOG_FILE, newChangelog)
fs.writeStringToFile(SOURCE_FILE, newSource :: string)

-- 5. Commit and tag
run({ "git", "add", MANIFEST_FILE, CHANGELOG_FILE, SOURCE_FILE })
run({ "git", "commit", "--quiet", "-m", `chore(release): {tag}` })
run({ "git", "tag", "--annotate", tag, "-m", tag })
print(`committed and tagged {tag}`)

if push then
	run({ "git", "push", "--atomic", REMOTE, BRANCH, tag })
	print(`pushed {BRANCH} and {tag}; the release workflow is starting`)
else
	print(`push when ready:\n\t{pushCommand}`)
end
