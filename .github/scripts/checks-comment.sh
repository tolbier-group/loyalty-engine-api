#!/usr/bin/env bash
# Rewrites the checks comment of every issue that the pull request of commit
# $SHA closes, in repository $REPO (step 11.23). The comment lists every job of
# the workflow runs of the pull request's head commit and, once it is merged,
# of its merge commit on main. With DRY_RUN set, it prints the comments
# instead of writing them.
set -euo pipefail

MARKER='<!-- checks-comment -->'

# The workflows' names by id, since a run's own name is its run-name.
WORKFLOWS=$(gh api "repos/$REPO/actions/workflows" \
  --jq '[.workflows[] | {key: (.id | tostring), value: .name}] | from_entries')

# The jobs of every run of a commit, but this workflow's, as table rows.
job_rows() {
  local sha=$1 run workflow
  gh api "repos/$REPO/actions/runs?head_sha=$sha&per_page=100" |
    jq -r --argjson names "$WORKFLOWS" \
      '.workflow_runs[] | select(.event != "workflow_run") | "\(.id) \($names[.workflow_id | tostring])"' |
    while read -r run workflow; do
      gh api "repos/$REPO/actions/runs/$run/jobs?per_page=100" |
        jq -r --arg workflow "$workflow" '
        .jobs[] |
        (if .status != "completed" then "⏳ \(.status | gsub("_"; " "))"
         elif .conclusion == "success" then "✅ success"
         elif .conclusion == "skipped" then "⏭️ skipped"
         elif .conclusion == "cancelled" then "⏹️ cancelled"
         else "❌ \(.conclusion)" end) as $outcome |
        "| [\($workflow) / \(.name)](\(.html_url)) | \($outcome) |"'
    done
}

table() {
  local rows
  rows=$(job_rows "$1")
  if [[ -z $rows ]]; then
    echo "No runs yet."
  else
    printf '| Check | Outcome |\n| --- | --- |\n%s\n' "$rows"
  fi
}

body() {
  local pr=$1 head=$2 merge=$3
  echo "$MARKER"
  echo "### Checks"
  echo
  echo "Pull request #$pr, commit \`${head:0:7}\`:"
  echo
  table "$head"
  if [[ -n $merge ]]; then
    echo
    echo "After the merge, \`main\` at \`${merge:0:7}\`:"
    echo
    table "$merge"
  fi
  echo
  echo "Updated $(date -u '+%Y-%m-%d %H:%M') UTC by the Checks comment workflow."
}

upsert() {
  local issue=$1 text=$2 id
  if [[ -n ${DRY_RUN:-} ]]; then
    printf -- '--- issue #%s ---\n%s\n' "$issue" "$text"
    return
  fi
  id=$(gh api "repos/$REPO/issues/$issue/comments" --paginate \
    --jq ".[] | select(.body | startswith(\"$MARKER\")) | .id" | head -n 1)
  if [[ -n $id ]]; then
    gh api -X PATCH "repos/$REPO/issues/comments/$id" -f body="$text" >/dev/null
  else
    gh api "repos/$REPO/issues/$issue/comments" -f body="$text" >/dev/null
  fi
}

for pr in $(gh api "repos/$REPO/commits/$SHA/pulls" --jq '.[].number'); do
  query='query($owner: String!, $name: String!, $pr: Int!) {
    repository(owner: $owner, name: $name) {
      pullRequest(number: $pr) {
        headRefOid
        mergeCommit { oid }
        closingIssuesReferences(first: 10) {
          nodes { number repository { nameWithOwner } }
        }
      }
    }
  }'
  pull=$(gh api graphql -f query="$query" -F owner="${REPO%/*}" \
    -F name="${REPO#*/}" -F pr="$pr" --jq '.data.repository.pullRequest')
  head=$(jq -r '.headRefOid' <<<"$pull")
  merge=$(jq -r '.mergeCommit.oid // ""' <<<"$pull")
  issues=$(jq -r --arg repo "$REPO" \
    '.closingIssuesReferences.nodes[] | select(.repository.nameWithOwner == $repo) | .number' <<<"$pull")
  [[ -z $issues ]] && continue
  text=$(body "$pr" "$head" "$merge")
  for issue in $issues; do
    upsert "$issue" "$text"
  done
done
