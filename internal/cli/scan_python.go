package cli

import (
	"regexp"
	"strings"
)

func pythonExe(path string) bool {
	name := path[strings.LastIndexAny(path, "/\\")+1:]
	switch strings.TrimSuffix(strings.ToLower(name), ".exe") {
	case "python", "python3", "py":
		return true
	}
	return false
}

// Only a single literal invocation, optionally with '-' for stdin.
var scanHeader = regexp.MustCompile(`^[ \t]*([a-zA-Z0-9_./+-]+)(?:[ \t]+-)?[ \t]*<<[ \t]*(['"]?)([a-zA-Z_][a-zA-Z0-9_]*)(['"]?)[ \t]*$`)

func pythonHeredoc(script string) string {
	header, rest, ok := strings.Cut(strings.ReplaceAll(script, "\r\n", "\n"), "\n")
	m := scanHeader.FindStringSubmatch(header)
	if !ok || m == nil || !pythonExe(m[1]) || m[2] != m[4] {
		return ""
	}
	for tail := rest; tail != ""; {
		line, next, _ := strings.Cut(tail, "\n")
		if line == m[3] {
			if strings.TrimSpace(next) != "" {
				return ""
			}
			return rest[:len(rest)-len(tail)]
		}
		// An unquoted delimiter permits shell expansion.
		if m[2] == "" && strings.ContainsAny(line, "$`\\") {
			return ""
		}
		tail = next
	}
	return ""
}

// Match one complete token at a time. Unsupported input rejects the whole
// body, so a partial literal never becomes a sequence of identifiers.
var scanToken = regexp.MustCompile(`^(?:[a-zA-Z_][a-zA-Z0-9_]*|[0-9]+|'(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*"|(?:\*\*|//|<<|>>)=?|[=!<>:+*/%&|^-]=|->|[][(){}.,:;=+*/%&|^~<>@-])`)

func pythonShape(body string) string {
	var shape strings.Builder
	body = strings.TrimSpace(body)
	for line := range strings.SplitSeq(strings.ReplaceAll(body, "\r\n", "\n"), "\n") {
		rest := strings.TrimLeft(line, " \t")
		if rest == "" {
			continue
		}
		// Newlines and leading indentation can change Python's block structure.
		shape.WriteString(line[:len(line)-len(rest)])
		for rest != "" {
			if strings.HasPrefix(rest, "'''") || strings.HasPrefix(rest, "\"\"\"") {
				return ""
			}
			token := scanToken.FindString(rest)
			if token == "" {
				return ""
			}
			rest = rest[len(token):]
			if len(rest) > 0 && (rest[0] == '\'' || rest[0] == '"') {
				// Interpolated strings can contain expressions. Don't hide them.
				switch strings.ToLower(token) {
				case "f", "fr", "rf", "t", "tr", "rt":
					return ""
				}
			}
			switch {
			case token == "." && len(rest) > 0 && rest[0] >= '0' && rest[0] <= '9':
				return ""
			case token[0] == '\'' || token[0] == '"':
				token = "<string>"
			case token[0] >= '0' && token[0] <= '9':
				if rest != "" && strings.ContainsRune(".abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_", rune(rest[0])) {
					return ""
				}
				token = "<integer>"
			}
			shape.WriteString(token)
			shape.WriteByte(' ')
			rest = strings.TrimLeft(rest, " \t")
		}
		shape.WriteByte('\n')
	}
	return shape.String()
}
