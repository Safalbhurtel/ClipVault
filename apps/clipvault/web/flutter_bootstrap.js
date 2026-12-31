{{flutter_js}}
{{flutter_build_config}}
// Ship both CanvasKit implementations needed by the JS build, never a CDN.
_flutter.loader.load({config: {renderer: 'canvaskit', preferWebParagraph: false}});
