{{/*
The GitLab and merge request settings shared by every pipeline.

Manifests call this from a comment line, so that they stay valid YAML:
  # {{ template "common" (dict "automerge" true) }}

args: automerge, label (optional), note (optional, merge request description)
*/}}
{{- define "common" }}
scms:
  default:
    kind: gitlab
    spec:
      owner: arldka
      repository: kubernetes-homelab
      username: oauth2
      token: '{{ env "UPDATECLI_GITLAB_TOKEN" }}'
      commitmessage:
        type: chore
        scope: deps
        hidecredit: true
actions:
  default:
    kind: gitlab/mergerequest
    scmid: default
    spec:
      automerge: {{ .automerge }}
      squash: true
      removesourcebranch: true
      labels:
        - dependencies
{{- if .automerge }}
        - automerge
{{- end }}
{{- with .label }}
        - {{ . }}
{{- end }}
{{- with .note }}
      body: '{{ . }}'
{{- end }}
{{- end }}
