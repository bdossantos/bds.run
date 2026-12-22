---
layout: default
title: Archives
description: "Tous les articles de bds.run classés par année et catégorie : récits de trail, bilans annuels, entraînements mensuels, matériel et astuces."
permalink: /archives.html
---

{% assign comp_count = site.categories["compétition"] | size %}
{% assign train_count = site.categories["entrainement"] | size %}
{% assign bilan_count = site.categories["bilan"] | size %}
{% assign other_count = site.posts.size | minus: comp_count | minus: train_count | minus: bilan_count %}

<h2>Archives <small class="secondary">({{ site.posts.size }} articles)</small></h2>

<div class="archive-filters" role="group" aria-label="Filtrer par catégorie" hidden>
  <button type="button" class="archive-filter" data-filter="all" aria-pressed="true">Tous ({{ site.posts.size }})</button>
  <button type="button" class="archive-filter outline" data-filter="compétition" aria-pressed="false">Compétitions ({{ comp_count }})</button>
  <button type="button" class="archive-filter outline" data-filter="entrainement" aria-pressed="false">Entrainements ({{ train_count }})</button>
  <button type="button" class="archive-filter outline" data-filter="bilan" aria-pressed="false">Bilans ({{ bilan_count }})</button>
  <button type="button" class="archive-filter outline" data-filter="autres" aria-pressed="false">Autres ({{ other_count }})</button>
</div>

<p class="archive-years" aria-label="Accès rapide par année">
{% assign nav_year = "" %}
{% for post in site.posts %}
  {% assign thisyear = post.date | date: "%Y" %}
  {% if nav_year != thisyear %}
    {% unless nav_year == "" %} · {% endunless %}
    {% assign nav_year = thisyear %}
    <a href="#y-{{ thisyear }}" data-year-link="{{ thisyear }}">{{ thisyear }}</a>
  {% endif %}
{% endfor %}
</p>

{% assign current_year = "" %}
{% for post in site.posts %}
  {% assign thisyear = post.date | date: "%Y" %}
  {% if current_year != thisyear %}
    {% unless current_year == "" %}
  </ul>
</section>
    {% endunless %}
    {% assign current_year = thisyear %}
<section class="archive-year" data-year="{{ thisyear }}">
  <h3 id="y-{{ thisyear }}">{{ thisyear }}</h3>
  <ul class="archive-list">
  {% endif %}
  {% assign primary_cat = post.categories | first | default: "" %}
  {% if primary_cat == "compétition" or primary_cat == "entrainement" or primary_cat == "bilan" %}
    {% assign filter_group = primary_cat %}
  {% else %}
    {% assign filter_group = "autres" %}
  {% endif %}
    <li data-category="{{ filter_group }}">
      <time datetime="{{ post.date | date: '%Y-%m-%d' }}">{{ post.date | date: "%d/%m" }}</time>
      <a href="{{ post.url }}">{{ post.title }}</a>
      {% if post.categories.size > 0 %}
      <small class="secondary">{{ post.categories | join: ", " }}</small>
      {% endif %}
    </li>
{% endfor %}
  </ul>
</section>

<script src="/assets/js/archives.js" defer></script>
