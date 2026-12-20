package model

import (
	"reflect"
	"testing"
)

func TestJSONMapValue(t *testing.T) {
	m := JSONMap{"root": "/media", "enabled": true, "count": 3}
	v, err := m.Value()
	if err != nil {
		t.Fatalf("Value() error: %v", err)
	}
	s, ok := v.(string)
	if !ok {
		t.Fatalf("Value() type = %T, want string", v)
	}
	if s == "" || s == "{}" {
		t.Errorf("Value() = %q, want serialized JSON", s)
	}
}

func TestJSONMapValueNil(t *testing.T) {
	var m JSONMap
	v, err := m.Value()
	if err != nil {
		t.Fatalf("Value() error: %v", err)
	}
	if v != "{}" {
		t.Errorf("nil Value() = %v, want {}", v)
	}
}

func TestJSONMapScan(t *testing.T) {
	cases := []struct {
		name string
		src  any
		want JSONMap
	}{
		{"from string", `{"root":"/media","enabled":true}`, JSONMap{"root": "/media", "enabled": true}},
		{"from bytes", []byte(`{"a":1}`), JSONMap{"a": float64(1)}},
		{"from nil", nil, JSONMap{}},
		{"from empty string", "", JSONMap{}},
	}
	for _, tt := range cases {
		t.Run(tt.name, func(t *testing.T) {
			var m JSONMap
			if err := m.Scan(tt.src); err != nil {
				t.Fatalf("Scan() error: %v", err)
			}
			if !reflect.DeepEqual(m, tt.want) {
				t.Errorf("Scan() = %#v, want %#v", m, tt.want)
			}
		})
	}
}

func TestJSONMapScanInvalid(t *testing.T) {
	var m JSONMap
	if err := m.Scan("not-json"); err == nil {
		t.Error("Scan() should error on invalid JSON")
	}
	if err := m.Scan(123); err == nil {
		t.Error("Scan() should error on unsupported type")
	}
}

func TestJSONMapRoundTrip(t *testing.T) {
	orig := JSONMap{"title": "星际穿越", "year": float64(2014), "tags": []any{"sci-fi", "太空"}}
	v, err := orig.Value()
	if err != nil {
		t.Fatal(err)
	}
	var got JSONMap
	if err := got.Scan(v); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(got, orig) {
		t.Errorf("round trip = %#v, want %#v", got, orig)
	}
}
