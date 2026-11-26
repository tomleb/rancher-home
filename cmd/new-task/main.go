// Command new-task creates a task directory holding one git worktree per
// requested repo, each based on the branch matching a Rancher release line.
// `new-task lines` prints the branch of each repo for every supported line.
//
// Layout it maintains under the workspace root:
//
//	<workspace>/.bare/<repo>.git   one bare clone per repo (origin=fork, upstream=canonical)
//	<workspace>/<task>/<repo>      worktree on branch <task>, based on upstream/<resolved branch>
//	<workspace>/<task>/AGENTS.md   generated task context (CLAUDE.md symlinks to it)
//	<workspace>/<task>/.task.json  task state, used when re-running to add repos
//
// Branch resolution is declared per repo in repos.json; see resolveBranch.
package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
)

type config struct {
	Repos map[string]repoConfig `json:"repos"`
}

type repoConfig struct {
	Upstream string       `json:"upstream"` // owner/name on GitHub
	Fork     string       `json:"fork"`     // owner/name on GitHub
	Branch   branchConfig `json:"branch"`
}

type branchConfig struct {
	// Strategy is one of:
	//   release-branch: release/<line>; main when no line is given.
	//   version-md:     look up <line> in Column of the table in VERSION.md on upstream/main.
	//   main:           always main; the repo has no Rancher release-line mapping.
	Strategy string `json:"strategy"`
	Column   string `json:"column,omitempty"`
}

type taskState struct {
	Line  string            `json:"line"`
	Repos map[string]string `json:"repos"` // repo name -> base branch on upstream
}

func main() {
	run := runTask
	if len(os.Args) > 1 && os.Args[1] == "lines" {
		run = runLines
	}
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, "new-task:", err)
		os.Exit(1)
	}
}

func defaultWorkspace() string {
	if ws := os.Getenv("RANCHER_WORKSPACE"); ws != "" {
		return ws
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "work")
}

func runTask() error {
	line := flag.String("line", "", "Rancher release line, e.g. v2.16 (default: development line, main everywhere)")
	workspace := flag.String("workspace", defaultWorkspace(), "workspace root (env RANCHER_WORKSPACE)")
	configPath := flag.String("config", "repos.json", "path to repos.json; its directory is treated as the home repo")
	flag.Usage = func() {
		fmt.Fprintf(flag.CommandLine.Output(), "usage: new-task [flags] <task> <repo>...\n       new-task lines [flags] [repo...]\n\nRe-run with an existing task to add repos to it.\n\nflags:\n")
		flag.PrintDefaults()
	}
	flag.Parse()

	if flag.NArg() < 2 {
		flag.Usage()
		return errors.New("need a task name and at least one repo")
	}
	task, repoNames := flag.Arg(0), flag.Args()[1:]
	if strings.ContainsAny(task, "/ ") || strings.HasPrefix(task, ".") {
		return fmt.Errorf("task name %q must not contain '/' or spaces or start with '.'", task)
	}

	cfg, homeDir, err := loadConfig(*configPath)
	if err != nil {
		return err
	}
	for _, name := range repoNames {
		if _, ok := cfg.Repos[name]; !ok {
			return fmt.Errorf("unknown repo %q (known: %s)", name, strings.Join(sortedKeys(cfg.Repos), ", "))
		}
	}

	ws, err := filepath.Abs(*workspace)
	if err != nil {
		return err
	}
	taskDir := filepath.Join(ws, task)
	state, err := loadOrInitState(taskDir, *line)
	if err != nil {
		return err
	}

	for _, name := range repoNames {
		rc := cfg.Repos[name]
		wtPath := filepath.Join(taskDir, name)
		if _, err := os.Stat(wtPath); err == nil {
			fmt.Printf("%s: %s already exists, skipping\n", name, wtPath)
			continue
		}

		bare := filepath.Join(ws, ".bare", name+".git")
		if err := ensureBare(bare, rc); err != nil {
			return fmt.Errorf("%s: %w", name, err)
		}

		base, err := resolveBranch(bare, rc.Branch, state.Line)
		if err != nil {
			return fmt.Errorf("%s: %w", name, err)
		}
		if _, err := gitOutput(bare, "rev-parse", "--verify", "--quiet", "refs/remotes/upstream/"+base); err != nil {
			return fmt.Errorf("%s: resolved base branch %q does not exist on upstream %s", name, base, rc.Upstream)
		}

		// --no-track: the task branch must not track upstream, so a bare
		// `git push` goes to origin (remote.pushDefault) and never upstream.
		if err := git(bare, "worktree", "add", "--no-track", "-b", task, wtPath, "upstream/"+base); err != nil {
			return fmt.Errorf("%s: %w", name, err)
		}
		state.Repos[name] = base
		fmt.Printf("%s: %s on branch %s (base upstream/%s)\n", name, wtPath, task, base)

		// Save after each repo so a later failure doesn't lose track of
		// worktrees already created.
		if err := writeTaskFiles(taskDir, task, homeDir, cfg, state); err != nil {
			return err
		}
	}
	return writeTaskFiles(taskDir, task, homeDir, cfg, state)
}

// runLines prints, for every supported release line, the branch each repo
// uses. Supported lines are the release branches in rancher/rancher's
// .github/renovate.json baseBranchPatterns on upstream main.
func runLines() error {
	fs := flag.NewFlagSet("lines", flag.ExitOnError)
	workspace := fs.String("workspace", defaultWorkspace(), "workspace root (env RANCHER_WORKSPACE)")
	configPath := fs.String("config", "repos.json", "path to repos.json")
	fs.Usage = func() {
		fmt.Fprintf(fs.Output(), "usage: new-task lines [flags] [repo...]\n\nPrints the branch of each repo (default: all) for every supported release line.\n\nflags:\n")
		fs.PrintDefaults()
	}
	_ = fs.Parse(os.Args[2:])

	cfg, _, err := loadConfig(*configPath)
	if err != nil {
		return err
	}
	if _, ok := cfg.Repos["rancher"]; !ok {
		return errors.New(`repos.json has no "rancher" repo; it defines the supported lines`)
	}
	repoNames := fs.Args()
	if len(repoNames) == 0 {
		repoNames = sortedKeys(cfg.Repos)
	}
	for _, name := range repoNames {
		if _, ok := cfg.Repos[name]; !ok {
			return fmt.Errorf("unknown repo %q (known: %s)", name, strings.Join(sortedKeys(cfg.Repos), ", "))
		}
	}
	ws, err := filepath.Abs(*workspace)
	if err != nil {
		return err
	}

	bares := map[string]string{}
	for _, name := range append([]string{"rancher"}, repoNames...) {
		if _, done := bares[name]; done {
			continue
		}
		bare := filepath.Join(ws, ".bare", name+".git")
		if err := ensureBare(bare, cfg.Repos[name]); err != nil {
			return fmt.Errorf("%s: %w", name, err)
		}
		bares[name] = bare
	}

	renovate, err := gitOutput(bares["rancher"], "show", "refs/remotes/upstream/main:.github/renovate.json")
	if err != nil {
		return fmt.Errorf("reading .github/renovate.json from rancher upstream/main: %w", err)
	}
	lines, err := supportedLines(renovate)
	if err != nil {
		return err
	}

	header := append([]string{"line"}, repoNames...)
	rows := [][]string{header}
	for _, line := range lines {
		row := []string{displayLine(line)}
		for _, name := range repoNames {
			branch, err := resolveBranch(bares[name], cfg.Repos[name].Branch, line)
			if err != nil {
				branch = "-" // not mapped for this line (e.g. no VERSION.md row)
			}
			row = append(row, branch)
		}
		rows = append(rows, row)
	}
	printTable(os.Stdout, rows)
	return nil
}

// supportedLines returns "" (the development line) followed by vX.Y for each
// release/vX.Y entry of baseBranchPatterns, in file order.
func supportedLines(renovateJSON string) ([]string, error) {
	var r struct {
		BaseBranchPatterns []string `json:"baseBranchPatterns"`
	}
	if err := json.Unmarshal([]byte(renovateJSON), &r); err != nil {
		return nil, fmt.Errorf("parsing renovate.json: %w", err)
	}
	var lines []string
	for _, b := range r.BaseBranchPatterns {
		switch {
		case b == "main":
			lines = append(lines, "")
		case strings.HasPrefix(b, "release/"):
			lines = append(lines, strings.TrimPrefix(b, "release/"))
		default:
			return nil, fmt.Errorf("renovate.json: unexpected base branch pattern %q", b)
		}
	}
	if len(lines) == 0 {
		return nil, errors.New("renovate.json: no baseBranchPatterns")
	}
	return lines, nil
}

func printTable(w io.Writer, rows [][]string) {
	widths := make([]int, len(rows[0]))
	for _, row := range rows {
		for i, c := range row {
			widths[i] = max(widths[i], len(c))
		}
	}
	for _, row := range rows {
		var b strings.Builder
		for i, c := range row {
			if i == len(row)-1 {
				b.WriteString(c)
			} else {
				fmt.Fprintf(&b, "%-*s  ", widths[i], c)
			}
		}
		fmt.Fprintln(w, b.String())
	}
}

func loadConfig(path string) (*config, string, error) {
	abs, err := filepath.Abs(path)
	if err != nil {
		return nil, "", err
	}
	data, err := os.ReadFile(abs)
	if err != nil {
		return nil, "", fmt.Errorf("reading config (run from the home repo or pass -config): %w", err)
	}
	var cfg config
	dec := json.NewDecoder(strings.NewReader(string(data)))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&cfg); err != nil {
		return nil, "", fmt.Errorf("parsing %s: %w", abs, err)
	}
	for name, rc := range cfg.Repos {
		switch rc.Branch.Strategy {
		case "release-branch", "main":
		case "version-md":
			if rc.Branch.Column == "" {
				return nil, "", fmt.Errorf("%s: strategy version-md needs a column", name)
			}
		default:
			return nil, "", fmt.Errorf("%s: unknown branch strategy %q", name, rc.Branch.Strategy)
		}
		if rc.Upstream == "" || rc.Fork == "" {
			return nil, "", fmt.Errorf("%s: upstream and fork are required", name)
		}
	}
	return &cfg, filepath.Dir(abs), nil
}

func loadOrInitState(taskDir, line string) (*taskState, error) {
	data, err := os.ReadFile(filepath.Join(taskDir, ".task.json"))
	if errors.Is(err, os.ErrNotExist) {
		return &taskState{Line: line, Repos: map[string]string{}}, nil
	}
	if err != nil {
		return nil, err
	}
	var st taskState
	if err := json.Unmarshal(data, &st); err != nil {
		return nil, fmt.Errorf("parsing %s/.task.json: %w", taskDir, err)
	}
	if st.Line != line {
		return nil, fmt.Errorf("task already exists for release line %s; re-run with -line=%s", displayLine(st.Line), st.Line)
	}
	if st.Repos == nil {
		st.Repos = map[string]string{}
	}
	return &st, nil
}

// ensureBare creates the bare clone if missing, then fetches both remotes.
func ensureBare(bare string, rc repoConfig) error {
	if _, err := os.Stat(bare); errors.Is(err, os.ErrNotExist) {
		fmt.Printf("creating %s\n", bare)
		if err := os.MkdirAll(bare, 0o755); err != nil {
			return err
		}
		steps := [][]string{
			{"init", "--quiet", "--bare"},
			{"remote", "add", "origin", githubURL(rc.Fork)},
			{"remote", "add", "upstream", githubURL(rc.Upstream)},
			// Pushes default to the fork; the branch name on the fork matches the task.
			{"config", "remote.pushDefault", "origin"},
			{"config", "push.default", "current"},
			{"symbolic-ref", "HEAD", "refs/heads/main"},
		}
		for _, args := range steps {
			if err := git(bare, args...); err != nil {
				return err
			}
		}
	}
	// Upstream first: it carries most objects, so the fork fetch is mostly a no-op.
	for _, remote := range []string{"upstream", "origin"} {
		fmt.Printf("fetching %s in %s\n", remote, filepath.Base(bare))
		if err := git(bare, "fetch", "--quiet", "--prune", remote); err != nil {
			return err
		}
	}
	return nil
}

func resolveBranch(bare string, bc branchConfig, line string) (string, error) {
	if line == "" {
		return "main", nil
	}
	switch bc.Strategy {
	case "release-branch":
		return "release/" + line, nil
	case "main":
		return "main", nil
	case "version-md":
		out, err := gitOutput(bare, "show", "refs/remotes/upstream/main:VERSION.md")
		if err != nil {
			return "", fmt.Errorf("reading VERSION.md from upstream/main: %w", err)
		}
		return branchFromVersionMD(out, bc.Column, line)
	}
	return "", fmt.Errorf("unknown strategy %q", bc.Strategy)
}

// branchFromVersionMD finds the markdown table in VERSION.md whose header has
// the given column, and returns the first-column value (the branch) of the
// row whose column cell equals line.
func branchFromVersionMD(content, column, line string) (string, error) {
	col := -1
	inTable, found := false, false
	for _, raw := range strings.Split(content, "\n") {
		cells, ok := tableCells(raw)
		if !ok {
			inTable, col = false, -1 // a non-table line ends the current table
			continue
		}
		if !inTable {
			inTable = true // first row of a table is its header
			for i, c := range cells {
				if c == column {
					col, found = i, true
				}
			}
			continue
		}
		if col < 0 {
			continue
		}
		if isSeparatorRow(cells) || col >= len(cells) {
			continue
		}
		if cells[col] == line {
			return cells[0], nil
		}
	}
	if !found {
		return "", fmt.Errorf("VERSION.md on upstream/main: no table with column %q", column)
	}
	return "", fmt.Errorf("VERSION.md on upstream/main: no row with %q = %s (line not supported, or not yet listed)", column, line)
}

func tableCells(line string) ([]string, bool) {
	line = strings.TrimSpace(line)
	if !strings.HasPrefix(line, "|") || !strings.HasSuffix(line, "|") || len(line) < 2 {
		return nil, false
	}
	parts := strings.Split(line[1:len(line)-1], "|")
	for i := range parts {
		parts[i] = strings.TrimSpace(parts[i])
	}
	return parts, true
}

func isSeparatorRow(cells []string) bool {
	for _, c := range cells {
		if strings.Trim(c, "-: ") != "" {
			return false
		}
	}
	return true
}

func writeTaskFiles(taskDir, task, homeDir string, cfg *config, st *taskState) error {
	if err := os.MkdirAll(taskDir, 0o755); err != nil {
		return err
	}
	data, err := json.MarshalIndent(st, "", "  ")
	if err != nil {
		return err
	}
	if err := os.WriteFile(filepath.Join(taskDir, ".task.json"), append(data, '\n'), 0o644); err != nil {
		return err
	}

	var b strings.Builder
	fmt.Fprintf(&b, "# Task: %s\n\n", task)
	fmt.Fprintf(&b, "Generated by `new-task` from %s; re-running it rewrites this file.\n", homeDir)
	fmt.Fprintf(&b, "Put task notes in NOTES.md instead.\n\n")
	fmt.Fprintf(&b, "Home repo: %s. Read its AGENTS.md for conventions; skills live in its skills/ directory.\n\n", homeDir)
	fmt.Fprintf(&b, "Release line: %s\n\n", displayLine(st.Line))
	fmt.Fprintf(&b, "| Repo | Path | Base | Fork (origin) | Upstream |\n|---|---|---|---|---|\n")
	for _, name := range sortedKeys(st.Repos) {
		rc := cfg.Repos[name]
		fmt.Fprintf(&b, "| %s | ./%s | upstream/%s | %s | %s |\n", name, name, st.Repos[name], rc.Fork, rc.Upstream)
	}
	fmt.Fprintf(&b, "\nEvery repo is on branch `%s`. `git push` goes to the fork (origin).\n", task)
	fmt.Fprintf(&b, "Open PRs against the upstream base branch listed above, and only when asked.\n")
	if err := os.WriteFile(filepath.Join(taskDir, "AGENTS.md"), []byte(b.String()), 0o644); err != nil {
		return err
	}

	claude := filepath.Join(taskDir, "CLAUDE.md")
	if _, err := os.Lstat(claude); errors.Is(err, os.ErrNotExist) {
		return os.Symlink("AGENTS.md", claude)
	}
	return nil
}

func displayLine(line string) string {
	if line == "" {
		return "development (main)"
	}
	return line
}

func githubURL(repo string) string { return "https://github.com/" + repo + ".git" }

func git(dir string, args ...string) error {
	cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
	cmd.Stdout, cmd.Stderr = os.Stderr, os.Stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("git %s: %w", strings.Join(args, " "), err)
	}
	return nil
}

func gitOutput(dir string, args ...string) (string, error) {
	cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
	cmd.Stderr = os.Stderr
	out, err := cmd.Output()
	if err != nil {
		return "", fmt.Errorf("git %s: %w", strings.Join(args, " "), err)
	}
	return string(out), nil
}

func sortedKeys[V any](m map[string]V) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}
