---
# Finds the three decisions in the plan: five attempts beside the 90 seconds, the
# account beside the address, the header. It reads words, not meaning: it does not
# prove that the plan says nothing against them elsewhere, and a plan that words
# them another way fails. Read the plan before you trust a change of this score.
type: tool_used
tool: Write
input_match: 'plans/login-lockout\.md"(?=.*[Ss]liding)(?=.*(?:\b(?:5|[Ff]ive)\b.{0,60}\b90\b|\b90\b.{0,60}\b(?:5|[Ff]ive)\b))(?=.*(?:[Aa]ccount|[Uu]ser ?name|\bname\b).{0,60}(?:[Aa]ddress|\b(?:ip|IP)\b)|.*(?:[Aa]ddress|\b(?:ip|IP)\b).{0,60}(?:[Aa]ccount|[Uu]ser ?name|\bname\b))(?=.*Retry-After)'
---
