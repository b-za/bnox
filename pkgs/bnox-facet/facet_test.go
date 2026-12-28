package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const xero = `{
  "graph_manifest": 1, "section": "bnox_xero", "version": "1.4.0",
  "streams": ["record.main"],
  "offers": { "read": ["Account", "Contact.Name"], "records": ["invoice.v1"] }
}`

const app = `{
  "graph_manifest": 1, "section": "app", "version": "0.1.0",
  "depends_on": { "bnox_xero": ">=1.2.0 <2", "bnox_graph_core": ">=9" },
  "requests": { "bnox_xero": { "read": ["Account.Code", "Contact.Name"], "records": ["invoice.v1"] } },
  "mapping": [ { "links": [ { "to": "bnox_xero.Account" }, { "to": "bnox_graph.Org" } ] } ]
}`

func testPlan(t *testing.T) (*Plan, string) {
	t.Helper()
	td, _ := filepath.Abs("testdata")
	p := &Plan{
		Facets: map[string]PlanFacet{"graph": {Host: "bnox_graph", Description: filepath.Join(td, "graph.json"), Schema: filepath.Join(td, "graph-manifest.schema.json")}},
		Installs: map[string]PlanInstall{
			"bnox_xero":         {Thing: "bnox_xero", Default: true, Orgs: []string{"-", "bg"}, Self: Self{Streams: []string{"record.main"}}, Facets: []string{"graph"}},
			"bnox_xero_scratch": {Thing: "bnox_xero", Orgs: []string{"scratch"}, Self: Self{Streams: []string{"record.main"}}, Facets: []string{"graph"}},
			"app":               {Thing: "app", Default: true, Orgs: []string{"-", "bg"}, Facets: []string{"graph"}},
			"app_scratch":       {Thing: "app", Orgs: []string{"scratch"}, Facets: []string{"graph"}},
		},
	}
	return p, t.TempDir()
}

func put(t *testing.T, dir, key, body string) {
	t.Helper()
	if err := os.WriteFile(filepath.Join(dir, key), []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
}

func run(t *testing.T, p *Plan, dir string) []Problem {
	t.Helper()
	s, err := LoadSet(p, dir)
	if err != nil {
		t.Fatal(err)
	}
	return s.Check()
}

func want(t *testing.T, ps []Problem, frags ...string) {
	t.Helper()
	if len(frags) == 0 && len(ps) > 0 {
		t.Fatalf("want no problems, got %v", ps)
	}
	for _, f := range frags {
		found := false
		for _, p := range ps {
			if strings.Contains(p.String(), f) {
				found = true
			}
		}
		if !found {
			t.Errorf("no problem containing %q in %v", f, ps)
		}
	}
	if len(ps) != len(frags) {
		t.Errorf("want %d problems, got %d: %v", len(frags), len(ps), ps)
	}
}

func TestAllPass(t *testing.T) {
	p, dir := testPlan(t)
	put(t, dir, "bnox_xero.facet.graph", xero)
	put(t, dir, "app.facet.graph", app)
	want(t, run(t, p, dir))
}

func TestOwnReferences(t *testing.T) {
	p, dir := testPlan(t)
	// links to its own types, with or without its section, and a request
	// to itself, are not bnox's to check (D123), even unoffered
	put(t, dir, "bnox_xero.facet.graph", strings.Replace(xero, `"offers"`, `"requests": { "bnox_xero": { "read": ["Nope"] } }, "mapping": [ { "links": [ { "to": "TB" }, { "to": "bnox_xero.Ledger" } ] } ], "offers"`, 1))
	want(t, run(t, p, dir))
	put(t, dir, "bnox_xero.facet.graph", strings.Replace(xero, `"offers"`, `"mapping": [ { "links": [ { "to": ".TB" } ] } ], "offers"`, 1))
	want(t, run(t, p, dir), `".TB" is not <section>.<item>`)
}

func TestOwnerNotAThing(t *testing.T) {
	p, dir := testPlan(t)
	put(t, dir, "bnox_xero.facet.graph", xero)
	put(t, dir, "app.facet.graph", strings.Replace(app, `"bnox_xero.Account"`, `"bnox_xero_recon.Item"`, 1))
	want(t, run(t, p, dir), `"bnox_xero_recon" is no thing on this host; a facet's owners are thing names (bnox D124)`)
}

func TestKeys(t *testing.T) {
	p, _ := testPlan(t)
	if k := p.Keys("bnox_xero", "graph"); len(k) != 1 || k[0] != "bnox_xero.facet.graph" {
		t.Errorf("default install key %v", k)
	}
	if k := p.Keys("app_scratch", "graph"); len(k) != 1 || k[0] != "app.org.scratch.facet.graph" {
		t.Errorf("further install key %v", k)
	}
}

func TestReferencesFail(t *testing.T) {
	p, dir := testPlan(t)
	put(t, dir, "bnox_xero.facet.graph", strings.Replace(xero, `"1.4.0"`, `"2.0.0"`, 1))
	put(t, dir, "app.facet.graph", strings.Replace(strings.Replace(app, `"Contact.Name"]`, `"Contact.Email"]`, 1), `"bnox_xero.Account"`, `"bnox_xero.Invoice"`, 1))
	ps := run(t, p, dir)
	// two orgs (- and bg) for each failing reference
	want(t, ps,
		`org -: "Contact.Email" is not in bnox_xero's offers.read[] | offers.write[]`,
		`org bg: "Contact.Email" is not in bnox_xero's`,
		`rule dependency-met: org -: bnox_xero is at 2.0.0, outside ">=1.2.0 <2"`,
		`rule dependency-met: org bg: bnox_xero is at 2.0.0`,
		`rule link-targets-an-offer: org -: "Invoice" is not in bnox_xero's offers.read[]`,
		`rule link-targets-an-offer: org bg: "Invoice"`,
	)
}

func TestPerOrg(t *testing.T) {
	p, dir := testPlan(t)
	put(t, dir, "bnox_xero.facet.graph", xero)
	put(t, dir, "app.facet.graph", app)
	// app's scratch install references bnox_xero in scratch, which has no
	// facet there yet
	put(t, dir, "app.org.scratch.facet.graph", app)
	want(t, run(t, p, dir),
		"rule request-names-an-offer: org scratch: bnox_xero has no graph facet for org scratch",
		"rule record-request-names-a-record-offer: org scratch: bnox_xero has no graph facet",
		"rule dependency-met: org scratch: bnox_xero has no graph facet",
		"rule link-targets-an-offer: org scratch: bnox_xero has no graph facet",
	)
	put(t, dir, "bnox_xero.org.scratch.facet.graph", xero)
	want(t, run(t, p, dir))
}

func TestShapeAndSelf(t *testing.T) {
	p, dir := testPlan(t)
	put(t, dir, "bnox_xero.facet.graph", strings.Replace(xero, `"record.main"`, `"record.nope"`, 1))
	put(t, dir, "app.facet.graph", `{"graph_manifest": 1, "section": "app"}`)
	want(t, run(t, p, dir),
		`bnox_xero.facet.graph: rule reads-own-stream: "record.nope" is not one of the thing's streams`,
		`app.facet.graph: does not match the hosting thing's schema`,
	)
	put(t, dir, "app.facet.graph", `{not json`)
	ps := run(t, p, dir)
	want(t, ps, `"record.nope"`, "app.facet.graph: not valid JSON")
}

// v0.11.2 (CHHA): a pattern in the schema's message reads as written, its
// backslashes not doubled
func TestShapePatternAsWritten(t *testing.T) {
	p, dir := testPlan(t)
	put(t, dir, "bnox_xero.facet.graph", strings.Replace(xero, `"version": "1.4.0"`, `"version": "1.4"`, 1))
	ps := run(t, p, dir)
	want(t, ps, `does not match pattern '^[0-9]+\.[0-9]+\.[0-9]+$'`)
	for _, pr := range ps {
		if strings.Contains(fmt.Sprint(pr), `\\`) {
			t.Errorf("doubled backslashes: %s", pr)
		}
	}
}

func TestDependentsOnDeploy(t *testing.T) {
	p, dir := testPlan(t)
	put(t, dir, "app.facet.graph", app)
	// bnox_xero's new facet drops Account: app breaks, and the deploy of
	// bnox_xero is the one refused
	put(t, dir, "bnox_xero.facet.graph", strings.Replace(xero, `"Account", `, ``, 1))
	ps := Touching(run(t, p, dir), []string{"bnox_xero.facet.graph"})
	want(t, ps,
		`app.facet.graph: rule request-names-an-offer: org -: "Account.Code"`,
		`app.facet.graph: rule request-names-an-offer: org bg: "Account.Code"`,
		`app.facet.graph: rule link-targets-an-offer: org -: "Account"`,
		`app.facet.graph: rule link-targets-an-offer: org bg: "Account"`,
	)
	// an unrelated deploy is not held by the breakage
	if ps := Touching(run(t, p, dir), []string{"other.facet.graph"}); len(ps) != 0 {
		t.Errorf("unrelated key: %v", ps)
	}
}

func TestNotices(t *testing.T) {
	p, dir := testPlan(t)
	put(t, dir, "ghost.facet.graph", xero)
	s, err := LoadSet(p, dir)
	if err != nil {
		t.Fatal(err)
	}
	if len(s.Notices) != 1 || !strings.Contains(s.Notices[0], "ghost.facet.graph") {
		t.Errorf("notices %v", s.Notices)
	}
}

func TestMatches(t *testing.T) {
	set := []string{"Product", "Contact.Name"}
	for _, c := range []struct {
		kind, v string
		ok      bool
	}{
		{"exact", "Product", true}, {"exact", "Product.Notes", false},
		{"item-or-type", "Product.Notes", true}, {"item-or-type", "Contact.Name", true},
		{"item-or-type", "Contact.Email", false}, {"item-or-type", "Contact", false},
		{"type", "Contact", true}, {"type", "Product", true}, {"type", "Invoice", false},
	} {
		if matches(c.kind, c.v, set) != c.ok {
			t.Errorf("matches(%s, %s) != %v", c.kind, c.v, c.ok)
		}
	}
}

func TestRange(t *testing.T) {
	for _, c := range []struct {
		v   any
		rng string
		ok  bool
	}{
		{"2.3.0", ">=2.3.0 <3", true}, {"2.2.9", ">=2.3.0 <3", false}, {"3.0.0", ">=2.3.0 <3", false},
		{"1.0.0", "", true}, {json.Number("3"), "=3", true}, {"3.0.1", "3", false}, {"3.1.0", ">3", true},
	} {
		v, err := version(c.v)
		if err != nil {
			t.Fatal(err)
		}
		if ok, err := inRange(v, c.rng); err != nil || ok != c.ok {
			t.Errorf("%v in %q: %v %v", c.v, c.rng, ok, err)
		}
	}
	if _, err := inRange([3]int{1}, ">=x"); err == nil {
		t.Error("bad range accepted")
	}
}

func TestDescriptionRefused(t *testing.T) {
	for name, body := range map[string]string{
		"version":   `{"facet":"g","description_version":2,"file_schema":"s"}`,
		"unknown":   `{"facet":"g","description_version":1,"file_schema":"s","extra":1}`,
		"owner":     `{"facet":"g","description_version":1,"file_schema":"s","references":[{"name":"a","each":"x[]","owner":"<o>","in":"y[]"}]}`,
		"both":      `{"facet":"g","description_version":1,"file_schema":"s","references":[{"name":"a","each":"x.<o>","owner":"<o>","in":"y[]","check":"version-in-range"}]}`,
		"self-in":   `{"facet":"g","description_version":1,"file_schema":"s","references":[{"name":"a","each":"x[]","owner":"self","in":"queues"}]}`,
		"match":     `{"facet":"g","description_version":1,"file_schema":"s","references":[{"name":"a","each":"x.<o>","owner":"<o>","in":"y[]","match":"fuzzy"}]}`,
		"entry":     `{"facet":"g","description_version":1,"file_schema":"s","entry":{"store":{"type":"path"}}}`,
		"no-vfield": `{"facet":"g","description_version":1,"file_schema":"s","references":[{"name":"a","each":"x.<o>","owner":"<o>","check":"version-in-range"}]}`,
	} {
		f := filepath.Join(t.TempDir(), "d.json")
		os.WriteFile(f, []byte(body), 0o644)
		if _, err := readDescription(f); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func TestB1Parses(t *testing.T) {
	if _, err := readDescription("testdata/graph.json"); err != nil {
		t.Fatal(err)
	}
}
