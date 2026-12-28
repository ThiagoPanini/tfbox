# Writes template.yaml as apply.sh sends it: CloudFormation takes at most 51,200 bytes of a
# template without a bucket. It drops the lines that are only a comment or empty, and leaves one
# space for each level. The lint of the role (.cfn-lint) runs it too: it measures what comes out,
# and refuses a template that would be read otherwise.
/^[ \t]*#/ || !NF { next }
# The open levels: from is the column of each one as written, and to, as sent.
{
  match($0, /^ */); at = RLENGTH; body = substr($0, at + 1)
  while (depth && from[depth] > at) depth--
  if (!depth || from[depth] < at) { to[depth + 1] = depth ? to[depth] + 1 : 0; from[++depth] = at }
  printf "%*s%s\n", to[depth], "", body
  # What follows a dash has a column of its own, where the next lines of the item start.
  while (body ~ /^- /) { at += 2; to[depth + 1] = to[depth] + 2; from[++depth] = at; body = substr(body, 3) }
}
