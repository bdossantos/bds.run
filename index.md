---
layout: default
title: Carnet d'entraînement, récits de trail et ultra-trail
description: "Carnet d'entraînement et récits de trail & ultra-trail de Benjamin Dos Santos : comptes rendus illustrés, traces GPS, profils altimétriques et statistiques."
---

{% for post in site.posts limit:8 %}
<section class="post-preview">
  <hgroup>
    <h2>
      <a href="{{ post.url }}">{{ post.title }}</a>
    </h2>
    <p>
      <time datetime="{{ post.date | date: '%Y-%m-%d' }}">
        {{ post.date | date: "%d/%m/%Y" }}
      </time>
      {%- if post.categories.size > 0 %} · {{ post.categories | join: ' · ' }}{% endif -%}
    </p>
  </hgroup>
  {% if post.distance or post.elevation or post.time %}
  <p class="post-metrics">
    {%- if post.country_emoji %}{{ post.country_emoji }} {% endif -%}
    {%- if post.distance %}{{ post.distance }}{% endif -%}
    {%- if post.elevation and post.elevation != 'n/a' %} · {{ post.elevation }} D+{% endif -%}
    {%- if post.time %} · {{ post.time | remove: ' h:m:s' | remove: ' h:m' }}{% endif -%}
  </p>
  {% endif %}
  {% unless post.categories contains 'entrainement' %}
  <p>{{ post.excerpt | strip_html | strip | truncatewords: 30 }}</p>
  {% endunless %}
</section>
{% endfor %}

<p><a href="/archives.html">Voir tous les articles →</a></p>
