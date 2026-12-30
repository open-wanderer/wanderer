package pluginsystem

import (
	"bytes"
	"encoding/json"
	"fmt"
	"strings"
)

const (
	ManifestVersion = "1.0"
	RuntimeWASM     = "wasm"

	PluginTypeTrails = "trails"

	AuthTypeOAuth2  = "oauth2"
	AuthTypeAPIKey  = "api_key"
	AuthTypeBearer  = "bearer"
	AuthTypeSession = "session"

	AuthRefreshModeHost   = "host"
	AuthRefreshModePlugin = "plugin"

	AuthPlacementQuery         = "query"
	AuthHeaderAuthorization    = "Authorization"
	AuthSchemeBearer           = "Bearer"
	TokenRequestFormatJSON     = "json"
	TokenAuthClientSecretPost  = "client_secret_post"
	TokenAuthClientSecretBasic = "client_secret_basic"

	HostRequestBodyTypeJSON      = "json"
	HostRequestBodyTypeForm      = "form"
	HostRequestBodyTypeMultipart = "multipart"
	MultipartSourceTrail         = "trail"
	MultipartSourceTrailGPX      = "trail.gpx"
	MultipartTrailFilename       = "trail.gpx"
)

type Manifest struct {
	ManifestVersion string               `json:"manifestVersion"`
	ID              string               `json:"id"`
	Type            string               `json:"type"`
	Name            string               `json:"name"`
	Description     string               `json:"description,omitempty"`
	Version         string               `json:"version"`
	Runtime         RuntimeManifest      `json:"runtime"`
	Capabilities    []CapabilityManifest `json:"capabilities"`
	Auth            AuthManifest         `json:"auth,omitempty"`
	Permissions     PermissionManifest   `json:"permissions,omitempty"`
	ConfigSchema    []ConfigField        `json:"configSchema,omitempty"`
	HostConfig      map[string]any       `json:"hostConfig,omitempty"`
	Metadata        map[string]any       `json:"metadata,omitempty"`
}

type RuntimeManifest struct {
	Type       string `json:"type"`
	Entrypoint string `json:"entrypoint"`
}

type CapabilityManifest struct {
	Name              string             `json:"name"`
	Version           string             `json:"version"`
	Export            string             `json:"export"`
	RequiredFunctions []string           `json:"requiredHostFunctions,omitempty"`
	Job               string             `json:"job,omitempty"`
	Supports          *CapabilitySupport `json:"supports,omitempty"`
}

type CapabilitySupport struct {
	Waypoints *struct{} `json:"waypoints,omitempty"`
}

// HasUnambiguousV2SendAuth reports whether sending can select auth without guessing.
func (m Manifest) HasUnambiguousV2SendAuth() bool {
	return len(m.Auth.Contexts) <= 1
}

// SupportsSendWaypoints reports whether the capability declares waypoint support.
func (c CapabilityManifest) SupportsSendWaypoints() bool {
	return c.Supports != nil && c.Supports.Waypoints != nil
}

// UnmarshalJSON rejects unsupported feature declarations instead of silently
// dropping them and advertising incomplete support.
func (s *CapabilitySupport) UnmarshalJSON(data []byte) error {
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(data, &fields); err != nil {
		return err
	}
	if fields == nil {
		return fmt.Errorf("capability supports must be an object")
	}
	var value CapabilitySupport
	for key, raw := range fields {
		if key != "waypoints" {
			return fmt.Errorf("unknown capability support %q", key)
		}
		var options map[string]json.RawMessage
		if err := json.Unmarshal(raw, &options); err != nil || options == nil {
			return fmt.Errorf("waypoints support must be an object")
		}
		if len(options) != 0 {
			return fmt.Errorf("waypoints support does not accept options")
		}
		value.Waypoints = &struct{}{}
	}
	*s = value
	return nil
}

func (c *CapabilityManifest) UnmarshalJSON(data []byte) error {
	type plain CapabilityManifest
	var value plain
	if err := json.Unmarshal(data, &value); err != nil {
		return err
	}
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(data, &fields); err != nil {
		return err
	}
	for key, raw := range fields {
		if strings.EqualFold(key, "supports") {
			if key != "supports" {
				return fmt.Errorf("unknown capability field %q", key)
			}
			if bytes.Equal(bytes.TrimSpace(raw), []byte("null")) {
				return fmt.Errorf("capability supports must be an object")
			}
		}
	}
	*c = CapabilityManifest(value)
	return nil
}

// TrailSendCapabilities describes the send protocol available to clients.
type TrailSendCapabilities struct {
	Protocol  string `json:"protocol"`
	Waypoints bool   `json:"waypoints"`
}

type ConfigField struct {
	Key          string              `json:"key"`
	Type         string              `json:"type"`
	Label        string              `json:"label,omitempty"`
	Labels       map[string]string   `json:"labels,omitempty"`
	Description  string              `json:"description,omitempty"`
	Descriptions map[string]string   `json:"descriptions,omitempty"`
	Options      []ConfigFieldOption `json:"options,omitempty"`
	Default      any                 `json:"default,omitempty"`
	Required     bool                `json:"required,omitempty"`
	Hidden       bool                `json:"hidden,omitempty"`
}

type ConfigFieldOption struct {
	Value  string            `json:"value"`
	Label  string            `json:"label,omitempty"`
	Labels map[string]string `json:"labels,omitempty"`
}

type AuthManifest struct {
	Contexts map[string]AuthContext `json:"contexts,omitempty"`
}

type AuthContext struct {
	Type                string            `json:"type"`
	Fields              []string          `json:"fields,omitempty"`
	AuthorizationURL    string            `json:"authorizationUrl,omitempty"`
	TokenURL            string            `json:"tokenUrl,omitempty"`
	Scopes              []string          `json:"scopes,omitempty"`
	ScopeSeparator      string            `json:"scopeSeparator,omitempty"`
	PKCE                bool              `json:"pkce,omitempty"`
	TokenRequestFormat  string            `json:"tokenRequestFormat,omitempty"`
	TokenAuth           string            `json:"tokenAuth,omitempty"`
	AuthorizationParams map[string]string `json:"authorizationParams,omitempty"`
	Refresh             *AuthRefresh      `json:"refresh,omitempty"`
	Placement           string            `json:"placement,omitempty"`
	Name                string            `json:"name,omitempty"`
	SecretField         string            `json:"secretField,omitempty"`
	SecretFields        []string          `json:"secretFields,omitempty"`
}

type AuthRefresh struct {
	Mode      string `json:"mode"`
	GrantType string `json:"grantType,omitempty"`
	Function  string `json:"function,omitempty"`
}

type PermissionManifest struct {
	Network   NetworkPermissions  `json:"network,omitempty"`
	Auth      []string            `json:"auth,omitempty"`
	Downloads DownloadPermissions `json:"downloads,omitempty"`
	Uploads   UploadPermissions   `json:"uploads,omitempty"`
}

type NetworkPermissions struct {
	Connectors []ConnectorTargetPermission `json:"connectors,omitempty"`
	Redirects  RedirectPermissions         `json:"redirects,omitempty"`
}

type ConnectorTargetPermission struct {
	Name                     string   `json:"name"`
	Type                     string   `json:"type"`
	FixedBaseURL             string   `json:"fixedBaseURL,omitempty"`
	ConfigKey                string   `json:"configKey,omitempty"`
	AllowedPathPrefixes      []string `json:"allowedPathPrefixes,omitempty"`
	Auth                     []string `json:"auth,omitempty"`
	SupportsMediaAuth        bool     `json:"supportsMediaAuth,omitempty"`
	SupportsStorageRedirects bool     `json:"supportsStorageRedirects,omitempty"`
	SupportsCustomTLS        bool     `json:"supportsCustomTLS,omitempty"`
}

type RedirectPermissions struct {
	Mode  string   `json:"mode,omitempty"`
	Hosts []string `json:"hosts,omitempty"`
}

type DownloadPermissions struct {
	MaxBytes     int64    `json:"maxBytes,omitempty"`
	ContentTypes []string `json:"contentTypes,omitempty"`
}

type UploadPermissions struct {
	MaxBytes     int64    `json:"maxBytes,omitempty"`
	ContentTypes []string `json:"contentTypes,omitempty"`
}

type HostRequestSpec struct {
	Method          string            `json:"method"`
	Target          RequestTarget     `json:"target"`
	Auth            string            `json:"auth,omitempty"`
	Headers         map[string]string `json:"headers,omitempty"`
	Body            *HostRequestBody  `json:"body,omitempty"`
	Expect          ResponseExpect    `json:"expect,omitempty"`
	FollowRedirects *bool             `json:"followRedirects,omitempty"`
}

type RequestTarget struct {
	Type      string       `json:"type"`
	Connector string       `json:"connector,omitempty"`
	Path      string       `json:"path,omitempty"`
	Query     []QueryParam `json:"query,omitempty"`
}

type QueryParam struct {
	Name  string `json:"name"`
	Value string `json:"value"`
}

type HostRequestBody struct {
	Type  string          `json:"type"`
	JSON  any             `json:"json,omitempty"`
	Form  []FormField     `json:"form,omitempty"`
	Parts []MultipartPart `json:"parts,omitempty"`
}

type FormField struct {
	Name  string `json:"name"`
	Value string `json:"value"`
}

type MultipartPart struct {
	Name        string `json:"name"`
	Source      string `json:"source,omitempty"`
	Filename    string `json:"filename,omitempty"`
	ContentType string `json:"contentType,omitempty"`
	JSON        any    `json:"json,omitempty"`
}

type ResponseExpect struct {
	ContentTypes []string `json:"contentTypes,omitempty"`
	MaxBytes     int64    `json:"maxBytes,omitempty"`
}

type TrackTransferPlan struct {
	Format   string          `json:"format"`
	Transfer HostRequestSpec `json:"transfer"`
}

type TrailSendPlan struct {
	Request HostRequestSpec `json:"request"`
}

type TrailSendWaypoint struct {
	ID          string   `json:"id"`
	Name        string   `json:"name,omitempty"`
	Description string   `json:"description,omitempty"`
	Lat         float64  `json:"lat"`
	Lon         float64  `json:"lon"`
	Ele         *float64 `json:"ele,omitempty"`
	Icon        string   `json:"icon,omitempty"`
}

type TrailSendRequested struct {
	Waypoints bool `json:"waypoints"`
}

type TrailSendV2Input struct {
	Instance         InstanceRef         `json:"instance"`
	Auth             map[string]any      `json:"auth,omitempty"`
	Config           map[string]any      `json:"config,omitempty"`
	Name             string              `json:"name,omitempty"`
	Trail            Track               `json:"trail"`
	Waypoints        []TrailSendWaypoint `json:"waypoints"`
	Requested        TrailSendRequested  `json:"requested"`
	State            json.RawMessage     `json:"state,omitempty"`
	PreviousResponse *TrailSendResponse  `json:"previousResponse,omitempty"`
	PreviousError    *TrailSendStepError `json:"previousError,omitempty"`
}

type TrailSendResponse struct {
	Status       int                 `json:"status"`
	HeaderValues map[string][]string `json:"headerValues,omitempty"`
	BodyBase64   string              `json:"bodyBase64,omitempty"`
}

type TrailSendStepError struct {
	Code      string `json:"code"`
	Execution string `json:"execution"`
}

type TrailSendV2Output struct {
	State       json.RawMessage  `json:"state,omitempty"`
	NextRequest *HostRequestSpec `json:"nextRequest,omitempty"`
	Result      *TrailSendResult `json:"result,omitempty"`
	Progress    *TrailSendResult `json:"progress,omitempty"`
}

type TrailSendRemoteResource struct {
	ID  string `json:"id"`
	URL string `json:"url,omitempty"`
}

type TrailSendComponentResult struct {
	Status string `json:"status"`
	Reason string `json:"reason,omitempty"`
}

type TrailSendWaypointResult struct {
	ID     string `json:"id"`
	Status string `json:"status"`
	Reason string `json:"reason,omitempty"`
}

type TrailSendWaypointCounts struct {
	Requested   int `json:"requested"`
	Transferred int `json:"transferred"`
	Skipped     int `json:"skipped"`
	Unknown     int `json:"unknown"`
}

type TrailSendResult struct {
	Status          string                    `json:"status"`
	RemoteResource  *TrailSendRemoteResource  `json:"remoteResource,omitempty"`
	Route           TrailSendComponentResult  `json:"route"`
	WaypointResults []TrailSendWaypointResult `json:"waypointResults"`
	WaypointCounts  TrailSendWaypointCounts   `json:"waypointCounts"`
	Warnings        []string                  `json:"warnings,omitempty"`
}

type PluginError struct {
	Code              string `json:"code"`
	Message           string `json:"message,omitempty"`
	RetryAfterSeconds *int   `json:"retryAfterSeconds,omitempty"`
}

type HostLogEntry struct {
	Level   string `json:"level"`
	Message string `json:"message"`
}
