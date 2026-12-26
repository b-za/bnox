package main

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// entry is one published (or about to be published) facet file.
type entry struct {
	key     string
	facet   string
	install string
	thing   string
	orgs    []string
	doc     any
	bad     bool // unreadable: references to it are not checked
}

// Problem is one failed check. Doc is the key of the facet that failed;
// Owner the key of the facet it was checked against (Doc itself for its
// own shape and self rules).
type Problem struct {
	Doc   string
	Owner string
	Msg   string
}

func (p Problem) String() string { return p.Doc + ": " + p.Msg }

// Set is the facets of one host, read from a folder of files named by their
// contracts-bucket keys.
type Set struct {
	plan    *Plan
	descs   map[string]*Description
	entries []*entry
	index   map[string]map[string]map[string]*entry // facet → thing → org → entry
	Notices []string
}

func loadDescriptions(p *Plan) (map[string]*Description, error) {
	descs := map[string]*Description{}
	names := make([]string, 0, len(p.Facets))
	for n := range p.Facets {
		names = append(names, n)
	}
	sort.Strings(names)
	for _, n := range names {
		d, err := readDescription(p.Facets[n].Description)
		if err != nil {
			return nil, fmt.Errorf("facet %s (hosted by %s): %v", n, p.Facets[n].Host, err)
		}
		if d.Facet != n {
			return nil, fmt.Errorf("facet %s (hosted by %s): its description names facet %q", n, p.Facets[n].Host, d.Facet)
		}
		descs[n] = d
	}
	return descs, nil
}

// LoadSet reads every file in dir whose name is a facet key of the plan.
func LoadSet(p *Plan, dir string) (*Set, error) {
	descs, err := loadDescriptions(p)
	if err != nil {
		return nil, err
	}
	s := &Set{plan: p, descs: descs, index: map[string]map[string]map[string]*entry{}}
	known := map[string]bool{}
	installs := make([]string, 0, len(p.Installs))
	for i := range p.Installs {
		installs = append(installs, i)
	}
	sort.Strings(installs)
	for _, i := range installs {
		in := p.Installs[i]
		for _, f := range in.Facets {
			if _, ok := descs[f]; !ok {
				return nil, fmt.Errorf("install %s uses facet %s, which no thing on this host hosts", i, f)
			}
			for _, k := range p.Keys(i, f) {
				known[k] = true
				b, err := os.ReadFile(filepath.Join(dir, k))
				if os.IsNotExist(err) {
					continue
				} else if err != nil {
					return nil, err
				}
				e := &entry{key: k, facet: f, install: i, thing: in.Thing}
				if in.Default {
					e.orgs = in.Orgs
				} else {
					e.orgs = []string{strings.TrimSuffix(strings.TrimPrefix(k, in.Thing+".org."), ".facet."+f)}
				}
				if e.doc, err = decodeJSON(b); err != nil {
					e.bad = true
				}
				s.entries = append(s.entries, e)
				for _, o := range e.orgs {
					if s.index[f] == nil {
						s.index[f] = map[string]map[string]*entry{}
					}
					if s.index[f][in.Thing] == nil {
						s.index[f][in.Thing] = map[string]*entry{}
					}
					s.index[f][in.Thing][o] = e
				}
			}
		}
	}
	files, err := os.ReadDir(dir)
	if err != nil {
		return nil, err
	}
	for _, f := range files {
		if !known[f.Name()] {
			s.Notices = append(s.Notices, fmt.Sprintf("%s: not a facet of an install on this host; not checked", f.Name()))
		}
	}
	return s, nil
}

// Check runs every check on every facet of the set.
func (s *Set) Check() []Problem {
	var out []Problem
	seen := map[Problem]bool{}
	for _, e := range s.entries {
		for _, p := range s.checkEntry(e) {
			if !seen[p] {
				seen[p] = true
				out = append(out, p)
			}
		}
	}
	return out
}

func (s *Set) checkEntry(e *entry) []Problem {
	d := s.descs[e.facet]
	pf := s.plan.Facets[e.facet]
	own := func(msg string) Problem { return Problem{Doc: e.key, Owner: e.key, Msg: msg} }
	if e.bad {
		return []Problem{own("not valid JSON")}
	}
	var out []Problem
	if err := shape(pf.Schema, e.doc); err != nil {
		out = append(out, own(err.Error()))
	}
	for _, m := range selfErrors(d, e.doc, s.plan.Installs[e.install].Self) {
		out = append(out, own(m))
	}
	always := map[string]bool{}
	for _, a := range d.AlwaysPresent {
		always[a] = true
	}
	for _, r := range d.References {
		if r.Owner == "self" {
			continue
		}
		each, _ := parsePath(r.Each)
		for _, h := range each.eval(e.doc) {
			v, ok := h.value.(string)
			if !ok {
				out = append(out, own(fmt.Sprintf("rule %s: %v is not a string", r.Name, h.value)))
				continue
			}
			owner := ""
			switch r.Owner {
			case "section-of-value":
				parts := strings.SplitN(v, ".", 2)
				if len(parts) != 2 {
					// no section part: the facet's own (bnox D123)
					continue
				}
				if parts[0] == "" || parts[1] == "" {
					out = append(out, own(fmt.Sprintf("rule %s: %q is not <section>.<item>", r.Name, v)))
					continue
				}
				owner, v = parts[0], parts[1]
			default:
				owner = h.vars[r.Owner]
			}
			// D123: a reference within the facet's own thing is the hosting
			// thing's to check, not bnox's (D109 F5: references to other things)
			if always[owner] || owner == e.thing {
				continue
			}
			if !s.isThing(owner) {
				out = append(out, own(fmt.Sprintf("rule %s: %q is no thing on this host; a facet's owners are thing names (bnox D124)", r.Name, owner)))
				continue
			}
			for _, o := range e.orgs {
				x := s.index[e.facet][owner][o]
				if x == nil {
					out = append(out, own(fmt.Sprintf("rule %s: org %s: %s has no %s facet for org %s", r.Name, o, owner, e.facet, o)))
					continue
				}
				if x.bad {
					continue
				}
				p := Problem{Doc: e.key, Owner: x.key}
				switch {
				case r.Check == "version-in-range":
					vp, _ := parsePath(d.VersionField)
					hs := vp.eval(x.doc)
					if len(hs) == 0 {
						p.Msg = fmt.Sprintf("rule %s: org %s: %s's facet has no %s", r.Name, o, owner, d.VersionField)
						out = append(out, p)
						continue
					}
					ver, err := version(hs[0].value)
					if err != nil {
						p.Msg = fmt.Sprintf("rule %s: org %s: %s's %s: %v", r.Name, o, owner, d.VersionField, err)
						out = append(out, p)
						continue
					}
					ok, err := inRange(ver, v)
					if err != nil {
						out = append(out, own(fmt.Sprintf("rule %s: %v", r.Name, err)))
					} else if !ok {
						p.Msg = fmt.Sprintf("rule %s: org %s: %s is at %v, outside %q", r.Name, o, owner, hs[0].value, v)
						out = append(out, p)
					}
				default:
					ip, _ := parsePath(r.In)
					set := ip.strings(x.doc)
					if !matches(r.Match, v, set) {
						p.Msg = fmt.Sprintf("rule %s: org %s: %q is not in %s's %s", r.Name, o, v, owner, r.In)
						out = append(out, p)
					}
				}
			}
		}
	}
	return out
}

func (s *Set) isThing(name string) bool {
	for _, in := range s.plan.Installs {
		if in.Thing == name {
			return true
		}
	}
	return false
}

// Touching keeps the problems a change to the given keys is responsible
// for: those of the changed facets themselves, and those of facets that
// depend on them (D109 F5: a deploy that would break a dependent).
func Touching(ps []Problem, changed []string) []Problem {
	c := map[string]bool{}
	for _, k := range changed {
		c[k] = true
	}
	var out []Problem
	for _, p := range ps {
		if c[p.Doc] || c[p.Owner] {
			out = append(out, p)
		}
	}
	return out
}
