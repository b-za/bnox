// Package main is bnox-facet: bnox's checks of facets (bnox D109, D108,
// spec 5KJN). A facet is a section of a thing's manifest that another
// thing, its hosting thing, defines. bnox checks a facet file against the
// hosting thing's description and JSON Schema, and its references against
// the facets published for the same orgs, without knowing what it means.
package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"sort"
	"strconv"
	"strings"

	"github.com/santhosh-tekuri/jsonschema/v6"
)

// ---- the plan: what bnox's build knows ------------------------------------

// Plan is written by bnox's Nix modules: the facets hosted on this host and
// the installs that use them.
type Plan struct {
	Facets   map[string]PlanFacet   `json:"facets"`
	Installs map[string]PlanInstall `json:"installs"`
}

// PlanFacet is a facet name's hosting thing and its shipped files.
type PlanFacet struct {
	Host        string `json:"host"`
	Description string `json:"description"`
	Schema      string `json:"schema"`
}

// PlanInstall is one install of a thing: the default (Default) or a
// further one, the orgs it serves, what its thing declares (for "self"
// rules) and the facets it uses.
type PlanInstall struct {
	Thing   string   `json:"thing"`
	Default bool     `json:"default"`
	Orgs    []string `json:"orgs"`
	Self    Self     `json:"self"`
	Facets  []string `json:"facets"`
}

// Self is what a thing declares in its manifest: its splits as
// "<kind>.<split>", its buckets and its state folders, by their names there.
type Self struct {
	Streams []string `json:"streams"`
	Buckets []string `json:"buckets"`
	State   []string `json:"state"`
}

func (s Self) list(in string) []string {
	switch in {
	case "streams":
		return s.Streams
	case "buckets":
		return s.Buckets
	case "state":
		return s.State
	}
	return nil
}

func readPlan(path string) (*Plan, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var p Plan
	d := json.NewDecoder(bytes.NewReader(b))
	d.DisallowUnknownFields()
	if err := d.Decode(&p); err != nil {
		return nil, fmt.Errorf("plan %s: %v", path, err)
	}
	return &p, nil
}

// Key is the contracts-bucket key of an install's facet for one org (D109
// F3): <thing>.facet.<name> for the default install, <thing>.org.<org>.facet.<name>
// for a further one.
func (p *Plan) Keys(install, facet string) []string {
	in := p.Installs[install]
	if in.Default {
		return []string{in.Thing + ".facet." + facet}
	}
	var ks []string
	for _, o := range in.Orgs {
		ks = append(ks, in.Thing+".org."+o+".facet."+facet)
	}
	return ks
}

// ---- the description --------------------------------------------------------

// Description is what a hosting thing ships for its facet (D109 F1, F7;
// bnox-graph TGG0 B1).
type Description struct {
	Facet              string                     `json:"facet"`
	DescriptionVersion int                        `json:"description_version"`
	Entry              map[string]json.RawMessage `json:"entry"`
	FileSchema         string                     `json:"file_schema"`
	VersionField       string                     `json:"version_field"`
	References         []Rule                     `json:"references"`
	AlwaysPresent      []string                   `json:"always_present"`
}

// Rule is a reference rule. Exactly one of In and Check is set.
//
//	each:  a path into the facet file giving values (strings)
//	owner: "self", "section-of-value", or a <var> bound in each
//	in:    a path into the owner's facet file giving the allowed values, or
//	       for "self" one of streams, buckets, state
//	match: exact (default), item-or-type, type
//	check: version-in-range
type Rule struct {
	Name  string `json:"name"`
	Each  string `json:"each"`
	Owner string `json:"owner"`
	In    string `json:"in,omitempty"`
	Match string `json:"match,omitempty"`
	Check string `json:"check,omitempty"`
}

func readDescription(path string) (*Description, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var d Description
	dec := json.NewDecoder(bytes.NewReader(b))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&d); err != nil {
		return nil, fmt.Errorf("description %s: %v", path, err)
	}
	if err := d.validate(); err != nil {
		return nil, fmt.Errorf("description %s: %v", path, err)
	}
	return &d, nil
}

func (d *Description) validate() error {
	if d.DescriptionVersion != 1 {
		return fmt.Errorf("description_version %d is not one bnox knows (1)", d.DescriptionVersion)
	}
	if d.Facet == "" {
		return fmt.Errorf("no facet name")
	}
	if d.FileSchema == "" {
		return fmt.Errorf("no file_schema")
	}
	// a thing's .bnox entry has one field bnox reads, the file's path
	for k, v := range d.Entry {
		var f struct {
			Type     string `json:"type"`
			Required bool   `json:"required"`
		}
		if k != "manifest" || json.Unmarshal(v, &f) != nil || f.Type != "path" {
			return fmt.Errorf("entry %s: bnox v1 knows only manifest, of type path", k)
		}
	}
	seen := map[string]bool{}
	for i, r := range d.References {
		if r.Name == "" {
			return fmt.Errorf("reference %d has no name", i)
		}
		if seen[r.Name] {
			return fmt.Errorf("reference %q twice", r.Name)
		}
		seen[r.Name] = true
		if err := r.validate(d); err != nil {
			return fmt.Errorf("reference %q: %v", r.Name, err)
		}
	}
	return nil
}

func (r Rule) validate(d *Description) error {
	each, err := parsePath(r.Each)
	if err != nil {
		return fmt.Errorf("each: %v", err)
	}
	if (r.In == "") == (r.Check == "") {
		return fmt.Errorf("needs exactly one of in and check")
	}
	switch r.Match {
	case "", "exact", "item-or-type", "type":
	default:
		return fmt.Errorf("match %q is not one bnox knows (exact, item-or-type, type)", r.Match)
	}
	switch r.Check {
	case "", "version-in-range":
	default:
		return fmt.Errorf("check %q is not one bnox knows (version-in-range)", r.Check)
	}
	if r.Check != "" && d.VersionField == "" {
		return fmt.Errorf("check %s needs the description's version_field", r.Check)
	}
	switch {
	case r.Owner == "self":
		// D108 point 1, D109 F6: a value names something the thing declares
		if r.In != "streams" && r.In != "buckets" && r.In != "state" {
			return fmt.Errorf("owner self takes in streams, buckets or state, not %q", r.In)
		}
		if r.Match != "" && r.Match != "exact" {
			return fmt.Errorf("owner self takes match exact")
		}
		if r.Check != "" {
			return fmt.Errorf("owner self takes no check")
		}
	case r.Owner == "section-of-value":
	case isVar(r.Owner):
		if !each.binds(r.Owner) {
			return fmt.Errorf("owner %s is not bound in each", r.Owner)
		}
	default:
		return fmt.Errorf("owner %q is not self, section-of-value or a <var> of each", r.Owner)
	}
	if r.In != "" && r.Owner != "self" {
		if _, err := parsePath(r.In); err != nil {
			return fmt.Errorf("in: %v", err)
		}
	}
	return nil
}

// ---- paths ------------------------------------------------------------------

// A path is alternatives separated by "|"; each a dotted list of segments:
// a field name, a field name followed by [] (each element of a list), [] alone,
// or a <var> (each key of a map, bound to the variable).
type path [][]segment

type segment struct {
	field string // a field name, or ""
	each  bool   // [] follows
	bind  string // <var>, when the segment is one
}

func isVar(s string) bool {
	return len(s) > 2 && s[0] == '<' && s[len(s)-1] == '>' && !strings.ContainsAny(s[1:len(s)-1], "<>.[]| ")
}

func parsePath(s string) (path, error) {
	var p path
	for _, alt := range strings.Split(s, "|") {
		alt = strings.TrimSpace(alt)
		if alt == "" {
			return nil, fmt.Errorf("an empty alternative in %q", s)
		}
		var segs []segment
		for _, part := range strings.Split(alt, ".") {
			seg := segment{}
			if strings.HasSuffix(part, "[]") {
				seg.each = true
				part = strings.TrimSuffix(part, "[]")
			}
			switch {
			case isVar(part):
				if seg.each {
					return nil, fmt.Errorf("%q: a <var> takes no []", alt)
				}
				seg.bind = part
			case part == "" && seg.each:
			case part == "" || strings.ContainsAny(part, "<>[]| "):
				return nil, fmt.Errorf("%q: bad segment %q", alt, part)
			default:
				seg.field = part
			}
			segs = append(segs, seg)
		}
		p = append(p, segs)
	}
	return p, nil
}

func (p path) binds(v string) bool {
	for _, alt := range p {
		found := false
		for _, s := range alt {
			if s.bind == v {
				found = true
			}
		}
		if !found {
			return false
		}
	}
	return true
}

// hit is a value a path reached, with the variables bound on the way.
type hit struct {
	value any
	vars  map[string]string
}

func (p path) eval(doc any) []hit {
	var out []hit
	for _, alt := range p {
		out = append(out, walk(doc, alt, map[string]string{})...)
	}
	return out
}

func walk(v any, segs []segment, vars map[string]string) []hit {
	if len(segs) == 0 {
		return []hit{{value: v, vars: vars}}
	}
	s := segs[0]
	rest := segs[1:]
	if s.bind != "" {
		m, ok := v.(map[string]any)
		if !ok {
			return nil
		}
		keys := make([]string, 0, len(m))
		for k := range m {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		var out []hit
		for _, k := range keys {
			nv := make(map[string]string, len(vars)+1)
			for a, b := range vars {
				nv[a] = b
			}
			nv[s.bind] = k
			out = append(out, walk(m[k], rest, nv)...)
		}
		return out
	}
	if s.field != "" {
		m, ok := v.(map[string]any)
		if !ok {
			return nil
		}
		x, ok := m[s.field]
		if !ok {
			return nil
		}
		v = x
	}
	if !s.each {
		return walk(v, rest, vars)
	}
	l, ok := v.([]any)
	if !ok {
		return nil
	}
	var out []hit
	for _, e := range l {
		out = append(out, walk(e, rest, vars)...)
	}
	return out
}

// strings of a path's hits; anything else is ignored (the schema is for shape)
func (p path) strings(doc any) []string {
	var out []string
	for _, h := range p.eval(doc) {
		if s, ok := h.value.(string); ok {
			out = append(out, s)
		}
	}
	return out
}

// ---- matching and versions --------------------------------------------------

// matches says whether value v is allowed by the set (D109 F7).
//
//	exact:        v is in the set
//	item-or-type: v, or a dotted prefix of v, is in the set
//	type:         v's part before its first dot is the part before the first
//	              dot of some item in the set
func matches(kind, v string, set []string) bool {
	in := map[string]bool{}
	types := map[string]bool{}
	for _, s := range set {
		in[s] = true
		types[strings.SplitN(s, ".", 2)[0]] = true
	}
	switch kind {
	case "item-or-type":
		parts := strings.Split(v, ".")
		for i := len(parts); i > 0; i-- {
			if in[strings.Join(parts[:i], ".")] {
				return true
			}
		}
		return false
	case "type":
		return types[strings.SplitN(v, ".", 2)[0]]
	default:
		return in[v]
	}
}

// version reads X, X.Y or X.Y.Z (missing parts are 0); a JSON number is a
// whole major version (bnox-graph G6HZ: version 3 reads as 3.0.0).
func version(v any) ([3]int, error) {
	var s string
	switch x := v.(type) {
	case string:
		s = x
	case json.Number:
		s = x.String()
	default:
		return [3]int{}, fmt.Errorf("version %v is not a string or a number", v)
	}
	var out [3]int
	parts := strings.Split(s, ".")
	if len(parts) > 3 {
		return out, fmt.Errorf("version %q is not X.Y.Z", s)
	}
	for i, p := range parts {
		n, err := strconv.Atoi(p)
		if err != nil || n < 0 {
			return out, fmt.Errorf("version %q is not X.Y.Z", s)
		}
		out[i] = n
	}
	return out, nil
}

func cmpVersion(a, b [3]int) int {
	for i := 0; i < 3; i++ {
		if a[i] != b[i] {
			if a[i] < b[i] {
				return -1
			}
			return 1
		}
	}
	return 0
}

// inRange: bnox's range form (D016, order.nix) with dotted versions: terms
// >=V >V <=V <V =V V separated by spaces, all of which must hold; "" is any.
func inRange(v [3]int, rng string) (bool, error) {
	for _, term := range strings.Fields(rng) {
		op := ""
		for _, o := range []string{">=", "<=", ">", "<", "="} {
			if strings.HasPrefix(term, o) {
				op = o
				break
			}
		}
		w, err := version(strings.TrimPrefix(term, op))
		if err != nil {
			return false, fmt.Errorf("range %q: %v", rng, err)
		}
		c := cmpVersion(v, w)
		ok := map[string]bool{">=": c >= 0, "<=": c <= 0, ">": c > 0, "<": c < 0, "=": c == 0, "": c == 0}[op]
		if !ok {
			return false, nil
		}
	}
	return true, nil
}

// ---- documents --------------------------------------------------------------

func decodeJSON(b []byte) (any, error) {
	d := json.NewDecoder(bytes.NewReader(b))
	d.UseNumber()
	var v any
	if err := d.Decode(&v); err != nil {
		return nil, err
	}
	if d.More() {
		return nil, fmt.Errorf("more than one JSON value")
	}
	return v, nil
}

// shape checks a facet file against its hosting thing's JSON Schema.
func shape(schemaPath string, doc any) error {
	c := jsonschema.NewCompiler()
	sch, err := c.Compile(schemaPath)
	if err != nil {
		return fmt.Errorf("the hosting thing's schema %s does not compile: %v", schemaPath, err)
	}
	if err := sch.Validate(doc); err != nil {
		// v0.11.2 (CHHA): the library quotes values Go-style, which doubles
		// every backslash (a pattern's \. printed as \\.); show them as written
		return fmt.Errorf("does not match the hosting thing's schema: %s", strings.ReplaceAll(err.Error(), `\\`, `\`))
	}
	return nil
}

// selfErrors checks the rules with owner "self" (D108 point 1, D109 F6).
func selfErrors(d *Description, doc any, self Self) []string {
	var out []string
	for _, r := range d.References {
		if r.Owner != "self" {
			continue
		}
		p, _ := parsePath(r.Each)
		have := self.list(r.In)
		for _, v := range p.strings(doc) {
			if !matches("exact", v, have) {
				out = append(out, fmt.Sprintf("rule %s: %q is not one of the thing's %s %v", r.Name, v, r.In, have))
			}
		}
	}
	return out
}
