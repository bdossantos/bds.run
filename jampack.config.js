// jampack.config.js

export default {
  css: {
    // Disabled because critters@0.0.22 reads stylesheets via Promise.all and
    // appends deferred <link> tags in completion order, randomly placing
    // custom.css before pico.min.css.
    inline_critical_css: false,
  },
};
