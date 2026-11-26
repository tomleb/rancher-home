package main

import (
	"strings"
	"testing"
)

const steveVersionMD = `Steve follows a pre-release (v0.x) strategy of semver.

| Steve Branch | Steve Minor version | Matching Rancher Version |
|--------------|---------------------|--------------------------|
| main | v0.11 | v2.17 |
| release/v0.10 | v0.10 | v2.16 |
| release/v0.9 | v0.9 | v2.15 |
`

const wranglerLikeVersionMD = `| Wrangler Branch | Wrangler Major version | Supported Kubernetes Versions |
|---|---|---|
| main | v3.8 | v1.26 - v1.37 |

| Other Branch | Rancher Minor Version |
|---|---|
| release/v9 | v2.16 |
`

func TestSupportedLines(t *testing.T) {
	got, err := supportedLines(`{"extends":["x"],"baseBranchPatterns":["main","release/v2.16","release/v2.15"]}`)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Join(got, ",") != ",v2.16,v2.15" {
		t.Fatalf("got %q", got)
	}
	if _, err := supportedLines(`{"baseBranchPatterns":["main","dev-*"]}`); err == nil {
		t.Fatal("want error for unexpected pattern")
	}
	if _, err := supportedLines(`{}`); err == nil {
		t.Fatal("want error for no patterns")
	}
}

func TestBranchFromVersionMD(t *testing.T) {
	tests := []struct {
		name, content, column, line, want string
		wantErr                           bool
		errContains                       string
	}{
		{name: "line missing from table, prose after it", content: steveVersionMD + "\nSome prose.\n", column: "Matching Rancher Version", line: "v2.9", wantErr: true, errContains: "no row"},
		{name: "column missing", content: steveVersionMD, column: "Nope", line: "v2.16", wantErr: true, errContains: "no table"},
		{name: "header-like row inside data does not reset table", content: wranglerLikeVersionMD, column: "Supported Kubernetes Versions", line: "v1.26 - v1.37", want: "main"},
		{name: "release branch", content: steveVersionMD, column: "Matching Rancher Version", line: "v2.16", want: "release/v0.10"},
		{name: "dev line maps to main", content: steveVersionMD, column: "Matching Rancher Version", line: "v2.17", want: "main"},
		{name: "unknown line", content: steveVersionMD, column: "Matching Rancher Version", line: "v2.6", wantErr: true},
		{name: "unknown column", content: steveVersionMD, column: "Rancher Minor Version", line: "v2.16", wantErr: true},
		{name: "column in second table", content: wranglerLikeVersionMD, column: "Rancher Minor Version", line: "v2.16", want: "release/v9"},
		{name: "exact match, not prefix", content: steveVersionMD, column: "Matching Rancher Version", line: "v2.1", wantErr: true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := branchFromVersionMD(tt.content, tt.column, tt.line)
			if tt.wantErr {
				if err == nil {
					t.Fatalf("want error, got %q", got)
				}
				if tt.errContains != "" && !strings.Contains(err.Error(), tt.errContains) {
					t.Fatalf("error %q does not contain %q", err, tt.errContains)
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			if got != tt.want {
				t.Fatalf("got %q, want %q", got, tt.want)
			}
		})
	}
}
